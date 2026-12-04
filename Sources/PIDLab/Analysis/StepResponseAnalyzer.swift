import Foundation

struct StepPoint: Identifiable, Sendable {
    var id: Double { timeMs }
    var timeMs: Double
    var value: Double
}

struct StepResponseResult: Sendable {
    var points: [StepPoint] = []
    var riseTimeMs: Double?
    var overshootPercent: Double?
    var latencyMs: Double?
    var isReliable: Bool = false
}

/// Estimates the closed loop step response from setpoint / gyro pairs using
/// Wiener deconvolution, the same idea used by PID tuning tools: treat the
/// gyro as the response of an unknown linear system driven by the setpoint.
enum StepResponseAnalyzer {

    static func compute(
        setpoint: [Double],
        gyro: [Double],
        sampleRate: Double,
        windowSize requestedWindow: Int = 1024
    ) -> StepResponseResult {
        let count = min(setpoint.count, gyro.count)
        guard count > 512, sampleRate > 200 else { return StepResponseResult() }

        let window = adjustedWindow(requestedWindow, available: count)
        guard let fft = ComplexFFT(count: window) else { return StepResponseResult() }

        let windowShape = FFTMath.hannWindow(count: window)
        let hop = window / 2
        let maxSegments = 40
        let maxTimeMs = 250.0
        let displaySamples = min(window / 2, Int(sampleRate * maxTimeMs / 1000))

        var accumulated = [Double](repeating: 0, count: displaySamples)
        var totalWeight = 0.0
        var usedSegments = 0
        var peakStickRate = 0.0
        var start = 0

        while start + window <= count, usedSegments < maxSegments {
            let setpointSlice = Array(setpoint[start..<(start + window)])
            let gyroSlice = Array(gyro[start..<(start + window)])

            // Only analyse segments where the pilot actually moved the sticks
            // enough for the deconvolution to be meaningful.
            let setpointMean = FFTMath.mean(setpointSlice)
            let setpointStd = FFTMath.standardDeviation(setpointSlice)
            guard let setpointRange = amplitude(of: setpointSlice),
                  setpointRange > 40,
                  setpointStd > 12 else {
                start += hop
                continue
            }
            peakStickRate = max(peakStickRate, setpointRange)
            let weight = min(setpointStd * setpointStd, 5000)
            let gyroMean = FFTMath.mean(gyroSlice)

            var setpointSignal = [Double](repeating: 0, count: window)
            var gyroSignal = [Double](repeating: 0, count: window)
            for i in 0..<window {
                setpointSignal[i] = (setpointSlice[i] - setpointMean) * windowShape[i]
                gyroSignal[i] = (gyroSlice[i] - gyroMean) * windowShape[i]
            }

            let x = fft.forward(real: setpointSignal, imaginary: [Double](repeating: 0, count: window))
            let y = fft.forward(real: gyroSignal, imaginary: [Double](repeating: 0, count: window))

            var crossReal = [Double](repeating: 0, count: window)
            var crossImaginary = [Double](repeating: 0, count: window)
            var power = [Double](repeating: 0, count: window)

            for k in 0..<window {
                let xr = x.real[k], xi = x.imaginary[k]
                let yr = y.real[k], yi = y.imaginary[k]
                // conj(X) * Y
                crossReal[k] = xr * yr + xi * yi
                crossImaginary[k] = xr * yi - xi * yr
                power[k] = xr * xr + xi * xi
            }

            let regularization = max(FFTMath.mean(power) * 0.05, 1e-9)
            var responseReal = [Double](repeating: 0, count: window)
            var responseImaginary = [Double](repeating: 0, count: window)
            for k in 0..<window {
                let denominator = power[k] + regularization
                responseReal[k] = crossReal[k] / denominator
                responseImaginary[k] = crossImaginary[k] / denominator
            }

            let impulse = fft.inverse(real: responseReal, imaginary: responseImaginary).real

            var step = [Double](repeating: 0, count: displaySamples)
            var running = 0.0
            for i in 0..<displaySamples {
                running += impulse[i]
                step[i] = running
            }

            // Normalise so the settled value is 1.0, which makes curves comparable.
            let tailCount = max(1, displaySamples / 10)
            let tail = Array(step.suffix(tailCount))
            let settled = FFTMath.mean(tail)
            guard settled.isFinite, abs(settled) > 1e-6 else {
                start += hop
                continue
            }
            for i in 0..<displaySamples {
                accumulated[i] += step[i] / settled * weight
            }
            totalWeight += weight
            usedSegments += 1
            start += hop
        }

        guard usedSegments > 0, totalWeight > 0 else { return StepResponseResult() }

        var points: [StepPoint] = []
        points.reserveCapacity(displaySamples)
        for i in 0..<displaySamples {
            let timeMs = Double(i) / sampleRate * 1000
            points.append(StepPoint(timeMs: timeMs, value: accumulated[i] / totalWeight))
        }

        points = smoothed(points, radius: 2)
        let metrics = measure(points)
        return StepResponseResult(
            points: points,
            riseTimeMs: metrics.riseTime,
            overshootPercent: metrics.overshoot,
            latencyMs: metrics.latency,
            isReliable: usedSegments >= 3 && peakStickRate >= 120
        )
    }

    private static func smoothed(_ points: [StepPoint], radius: Int) -> [StepPoint] {
        guard points.count > radius * 2 else { return points }
        var result = points
        for index in points.indices {
            let lower = max(0, index - radius)
            let upper = min(points.count - 1, index + radius)
            var sum = 0.0
            for j in lower...upper { sum += points[j].value }
            result[index].value = sum / Double(upper - lower + 1)
        }
        return result
    }

    private static func adjustedWindow(_ requested: Int, available: Int) -> Int {
        let limit = max(512, min(requested, available))
        var size = 512
        while size * 2 <= limit { size *= 2 }
        return size
    }

    private static func amplitude(of values: [Double]) -> Double? {
        guard let minimum = values.min(), let maximum = values.max() else { return nil }
        return maximum - minimum
    }

    private static func measure(_ points: [StepPoint]) -> (riseTime: Double?, overshoot: Double?, latency: Double?) {
        guard points.count > 8 else { return (nil, nil, nil) }

        let settled = FFTMath.mean(Array(points.suffix(max(1, points.count / 10))).map(\.value))

        func firstTime(reaching threshold: Double) -> Double? {
            guard settled != 0 else { return nil }
            for point in points where point.value >= settled * threshold {
                return point.timeMs
            }
            return nil
        }

        let latency = firstTime(reaching: 0.1)
        let rise = firstTime(reaching: 0.9)
        let peak = points.map(\.value).max() ?? settled
        let overshoot = settled != 0 ? max(0, (peak - settled) / abs(settled) * 100) : nil

        return (rise, overshoot, latency)
    }
}
