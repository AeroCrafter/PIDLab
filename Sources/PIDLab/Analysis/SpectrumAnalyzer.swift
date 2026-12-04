import Foundation

struct SpectrumPeak: Identifiable, Hashable, Sendable {
    var id = UUID()
    var frequency: Double
    var levelDB: Double
    var prominenceDB: Double

    var isSignificant: Bool { prominenceDB >= 6 && levelDB > -60 }
}

struct SpectrumPoint: Identifiable, Sendable {
    var id: Double { frequency }
    var frequency: Double
    var levelDB: Double
}

struct SpectrumResult: Sendable {
    var frequencies: [Double] = []
    var levelsDB: [Double] = []
    var noiseFloorDB: Double = -90
    var highFrequencyRMS: Double = 0
    var peaks: [SpectrumPeak] = []
    /// Frequency where broadband noise starts climbing out of the control band,
    /// measured against the 30–60 Hz reference level. Used for filter advice.
    var noiseKneeHz: Double?

    var points: [SpectrumPoint] {
        zip(frequencies, levelsDB).map { SpectrumPoint(frequency: $0, levelDB: $1) }
    }
}

enum SpectrumAnalyzer {

    /// Welch averaged amplitude spectrum expressed in dB relative to 1 °/s.
    static func analyze(
        signal: [Double],
        sampleRate: Double,
        maxFrequency: Double = 1000,
        segmentSize requestedSegment: Int = 2048
    ) -> SpectrumResult {
        guard signal.count > 64, sampleRate > 100 else { return SpectrumResult() }

        let segment = adjustedSegment(requestedSegment, available: signal.count)
        guard let fft = ComplexFFT(count: segment) else { return SpectrumResult() }

        let window = FFTMath.hannWindow(count: segment)
        let windowSum = window.reduce(0, +)
        let hop = segment / 2

        var accumulated = [Double](repeating: 0, count: segment / 2)
        var segmentCount = 0

        var start = 0
        while start + segment <= signal.count, segmentCount < 300 {
            let slice = Array(signal[start..<(start + segment)])
            let average = FFTMath.mean(slice)

            var real = [Double](repeating: 0, count: segment)
            let imaginary = [Double](repeating: 0, count: segment)
            for i in 0..<segment {
                real[i] = (slice[i] - average) * window[i]
            }

            let transformed = fft.forward(real: real, imaginary: imaginary)
            let magnitudes = fft.magnitude(re: transformed.real, im: transformed.imaginary)

            for bin in 1..<(segment / 2) {
                accumulated[bin] += (2 * magnitudes[bin]) / windowSum
            }
            segmentCount += 1
            start += hop
        }

        guard segmentCount > 0 else { return SpectrumResult() }

        let binWidth = sampleRate / Double(segment)
        var frequencies: [Double] = []
        var levels: [Double] = []

        for bin in 1..<(segment / 2) {
            let frequency = Double(bin) * binWidth
            guard frequency <= maxFrequency else { break }
            let amplitude = accumulated[bin] / Double(segmentCount)
            frequencies.append(frequency)
            levels.append(20 * log10(max(amplitude, 1e-7)))
        }

        guard !levels.isEmpty else { return SpectrumResult() }

        let smoothed = smoothedLevels(levels, radius: 1)
        let noiseFloor = FFTMath.median(smoothed)
        let peaks = findPeaks(frequencies: frequencies, levels: smoothed, noiseFloor: noiseFloor)

        // Broadband energy above the control band, expressed as °/s RMS.
        var noisePower = 0.0
        for (index, frequency) in frequencies.enumerated() where frequency >= 120 {
            let amplitude = pow(10, smoothed[index] / 20)
            noisePower += amplitude * amplitude
        }

        return SpectrumResult(
            frequencies: frequencies,
            levelsDB: smoothed,
            noiseFloorDB: noiseFloor,
            highFrequencyRMS: noisePower.squareRoot(),
            peaks: peaks,
            noiseKneeHz: noiseKnee(frequencies: frequencies, levels: smoothed, peaks: peaks)
        )
    }

    /// PID Toolbox style filter cue: walk upwards from the control band and find
    /// the first frequency where broadband noise stays above its own reference.
    /// Narrow resonances are skipped on purpose: those belong to the notch
    /// filters, not to the lowpass corner.
    private static func noiseKnee(frequencies: [Double], levels: [Double], peaks: [SpectrumPeak]) -> Double? {
        let reference = levels.indices.filter { frequencies[$0] >= 30 && frequencies[$0] <= 60 }.map { levels[$0] }
        guard reference.count >= 3 else { return nil }
        let floor = FFTMath.median(reference)
        let threshold = floor + 8

        var run = 0
        for index in frequencies.indices {
            let frequency = frequencies[index]
            guard frequency >= 60 else { continue }
            if frequency > 500 { break }

            let isResonance = peaks.contains { abs($0.frequency - frequency) < 30 && $0.prominenceDB > 6 }
            if !isResonance, levels[index] > threshold {
                run += 1
                if run >= 4 { return frequencies[max(0, index - 3)] }
            } else {
                run = 0
            }
        }
        return nil
    }

    private static func adjustedSegment(_ requested: Int, available: Int) -> Int {
        let limit = max(256, min(requested, available))
        var size = 256
        while size * 2 <= limit { size *= 2 }
        return size
    }

    private static func smoothedLevels(_ values: [Double], radius: Int) -> [Double] {
        guard radius > 0, values.count > radius * 2 else { return values }
        var result = values
        for i in values.indices {
            let lower = max(0, i - radius)
            let upper = min(values.count - 1, i + radius)
            var sum = 0.0
            for j in lower...upper { sum += values[j] }
            result[i] = sum / Double(upper - lower + 1)
        }
        return result
    }

    private static func findPeaks(frequencies: [Double], levels: [Double], noiseFloor: Double) -> [SpectrumPeak] {
        guard levels.count > 12 else { return [] }
        var candidates: [SpectrumPeak] = []
        let neighbourhood = 12

        for i in 2..<(levels.count - 2) {
            let level = levels[i]
            guard level > levels[i - 1], level >= levels[i + 1] else { continue }
            guard frequencies[i] >= 25, frequencies[i] <= 900 else { continue }

            let lower = max(0, i - neighbourhood)
            let upper = min(levels.count - 1, i + neighbourhood)
            var surrounding: [Double] = []
            for j in lower...upper where abs(j - i) > 3 { surrounding.append(levels[j]) }
            guard !surrounding.isEmpty else { continue }
            let localFloor = FFTMath.median(surrounding)
            let prominence = level - localFloor

            guard prominence > 5, level > noiseFloor else { continue }
            candidates.append(SpectrumPeak(frequency: frequencies[i], levelDB: level, prominenceDB: prominence))
        }

        candidates.sort { $0.levelDB > $1.levelDB }

        var selected: [SpectrumPeak] = []
        for candidate in candidates where selected.allSatisfy({ abs($0.frequency - candidate.frequency) > 30 }) {
            selected.append(candidate)
            if selected.count == 3 { break }
        }
        return selected
    }
}
