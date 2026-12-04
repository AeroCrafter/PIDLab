import Foundation

struct AxisAnalysis: Identifiable, Sendable {
    enum Axis: Int, CaseIterable, Sendable {
        case roll = 0, pitch = 1, yaw = 2
        var name: String {
            switch self {
            case .roll: return "Roll"
            case .pitch: return "Pitch"
            case .yaw: return "Yaw"
            }
        }
    }

    var id: Axis { axis }
    var axis: Axis
    var spectrum: SpectrumResult
    var step: StepResponseResult?
    var rmsGyro: Double
    var noiseFloorDB: Double
    var topPeak: SpectrumPeak?
}

struct FlightIssue: Identifiable, Hashable, Sendable {
    enum Severity: String, Sendable {
        case good, info, warning, critical

        var label: String {
            switch self {
            case .good: return "Good"
            case .info: return "Info"
            case .warning: return "Warning"
            case .critical: return "Critical"
            }
        }
    }

    var id = UUID()
    var title: String
    var detail: String
    var severity: Severity
}

struct FlightAnalysis: Sendable {
    var axes: [AxisAnalysis] = []
    var score: Int = 0
    var issues: [FlightIssue] = []
    var motorBalancePercent: Double?
    var analyzedAt = Date()

    var noiseLabel: String {
        let noise = axes.map(\.spectrum.highFrequencyRMS).max() ?? 0
        switch noise {
        case 8...: return "High"
        case 3...: return "Medium"
        default: return "Low"
        }
    }

    var propWashLabel: String {
        let lowFrequency = axes.compactMap { analysis -> Double? in
            analysis.spectrum.peaks
                .filter { $0.frequency >= 25 && $0.frequency <= 90 }
                .map(\.prominenceDB)
                .max()
        }.max() ?? 0
        if lowFrequency > 10 { return "High" }
        if lowFrequency > 6 { return "Medium" }
        return "Low"
    }

    var motorBalanceLabel: String {
        guard let balance = motorBalancePercent else { return "No data" }
        if balance < 3 { return "Excellent" }
        if balance < 6 { return "Good" }
        return "Check"
    }

    var averageOvershoot: Double? {
        let values = axes.compactMap { $0.step?.isReliable == true ? $0.step?.overshootPercent : nil }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    var averageRiseTime: Double? {
        let values = axes.compactMap { $0.step?.isReliable == true ? $0.step?.riseTimeMs : nil }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}

enum FlightAnalyzer {

    static func analyze(log: FlightLogData) -> FlightAnalysis {
        var analysis = FlightAnalysis()

        for axis in AxisAnalysis.Axis.allCases {
            let gyro = log.axes[axis.rawValue].gyro
            guard gyro.count > 200 else { continue }

            let spectrum = SpectrumAnalyzer.analyze(signal: gyro, sampleRate: log.sampleRate)
            let rms = rmsValue(gyro)

            var step: StepResponseResult?
            let setpoint = log.axes[axis.rawValue].setpoint
            if log.hasSetpoint, setpoint.count == gyro.count {
                let result = StepResponseAnalyzer.compute(
                    setpoint: setpoint,
                    gyro: gyro,
                    sampleRate: log.sampleRate
                )
                step = result.points.isEmpty ? nil : result
            }

            analysis.axes.append(
                AxisAnalysis(
                    axis: axis,
                    spectrum: spectrum,
                    step: step,
                    rmsGyro: rms,
                    noiseFloorDB: spectrum.noiseFloorDB,
                    topPeak: spectrum.peaks.first
                )
            )
        }

        analysis.motorBalancePercent = motorBalance(log: log)
        analysis.score = score(for: &analysis, log: log)
        return analysis
    }

    // MARK: - Metrics

    private static func rmsValue(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let mean = FFTMath.mean(values)
        let sum = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
        return (sum / Double(values.count)).squareRoot()
    }

    private static func motorBalance(log: FlightLogData) -> Double? {
        guard log.hasMotors else { return nil }
        let count = log.motors[0].count
        guard count > 0, log.motors.allSatisfy({ $0.count == count }) else { return nil }

        // Use the upper part of this flight's own throttle range. A fixed 1400 µs
        // cutoff throws away nearly every sample on a gentle flight and reports
        // the balance from a handful of full throttle moments.
        let throttles = log.throttle.filter { $0 > 0 }
        guard let lowestThrottle = throttles.min(),
              let highestThrottle = throttles.max(),
              highestThrottle - lowestThrottle > 50 else { return nil }
        let cutoff = lowestThrottle + (highestThrottle - lowestThrottle) * 0.6

        var averages = [Double](repeating: 0, count: 4)
        var samples = 0

        for i in 0..<count {
            let throttle = i < log.throttle.count ? log.throttle[i] : 0
            guard throttle >= cutoff else { continue }
            for motor in 0..<4 { averages[motor] += log.motors[motor][i] }
            samples += 1
        }

        guard samples > 20 else { return nil }
        averages = averages.map { $0 / Double(samples) }
        guard let minimum = averages.min(), let maximum = averages.max() else { return nil }
        let mean = FFTMath.mean(averages)
        guard mean > 1 else { return nil }
        return (maximum - minimum) / mean * 100
    }

    // MARK: - Scoring

    private static func score(for analysis: inout FlightAnalysis, log: FlightLogData) -> Int {
        var score = 100.0
        var issues: [FlightIssue] = []

        // Broadband gyro noise above the control band.
        let worstNoise = analysis.axes.map(\.spectrum.highFrequencyRMS).max() ?? 0
        score -= min(22, max(0, (worstNoise - 2) * 1.2))
        if worstNoise > 12 {
            issues.append(FlightIssue(
                title: "Gyro noise is high",
                detail: String(format: "Broadband noise above 120 Hz is %.1f °/s RMS. Check propeller condition and gyro/filter setup.", worstNoise),
                severity: .critical
            ))
        } else if worstNoise > 6 {
            issues.append(FlightIssue(
                title: "Gyro noise above average",
                detail: String(format: "Broadband noise above 120 Hz is %.1f °/s RMS. A tune can usually recover some of it.", worstNoise),
                severity: .warning
            ))
        }

        // Resonances. Peaks that appear on several axes are the same physical
        // vibration, so they are reported once with the affected axes listed
        // instead of repeating near-identical cards.
        var resonancePenalty = 0.0
        var grouped: [String: (band: String, axes: Set<String>, peak: SpectrumPeak)] = [:]

        for axis in analysis.axes {
            for peak in axis.spectrum.peaks where peak.prominenceDB >= 8 {
                let band: String
                if peak.frequency >= 90 && peak.frequency <= 240 {
                    band = "resonance"
                    resonancePenalty += 6
                } else if peak.frequency > 240 {
                    band = "motor noise"
                    resonancePenalty += 4
                } else {
                    band = "low frequency wobble"
                    resonancePenalty += 4
                }

                let key = "\(band)-\(Int(peak.frequency / 30))"
                if var existing = grouped[key] {
                    existing.axes.insert(axis.axis.name)
                    if peak.prominenceDB > existing.peak.prominenceDB { existing.peak = peak }
                    grouped[key] = existing
                } else {
                    grouped[key] = (band, [axis.axis.name], peak)
                }
            }
        }

        for (_, group) in grouped.sorted(by: { $0.value.peak.prominenceDB > $1.value.peak.prominenceDB }) {
            let peak = group.peak
            let axes = group.axes.sorted().joined(separator: ", ")
            let issue: FlightIssue
            switch group.band {
            case "resonance":
                issue = FlightIssue(
                    title: String(format: "Resonance near %.0f Hz", peak.frequency),
                    detail: String(format: "%@: a sharp peak stands %.0f dB above the local noise floor. Cover this band with the dynamic notch, or stiffen the frame.", axes, peak.prominenceDB),
                    severity: .warning
                )
            case "motor noise":
                issue = FlightIssue(
                    title: String(format: "Motor noise around %.0f Hz", peak.frequency),
                    detail: "\(axes): high frequency energy usually comes from props, motors or a soft mount.",
                    severity: .info
                )
            default:
                issue = FlightIssue(
                    title: String(format: "Low frequency wobble near %.0f Hz", peak.frequency),
                    detail: "\(axes): this band behaves like prop wash or a slow oscillation. Try slightly more D or a higher idle.",
                    severity: .info
                )
            }
            issues.append(issue)
        }
        score -= min(20, resonancePenalty)

        // Step response quality. Only reliable estimates are scored: a flight
        // without sharp stick inputs must not be judged on numbers the UI
        // already marks as low confidence.
        let reliableSteps = analysis.axes.compactMap(\.step).filter(\.isReliable)
        if !reliableSteps.isEmpty {
            let overshoots = reliableSteps.compactMap(\.overshootPercent)
            if let average = overshoots.isEmpty ? nil : overshoots.reduce(0, +) / Double(overshoots.count) {
                if average > 25 {
                    score -= min(14, (average - 25) * 0.9)
                    issues.append(FlightIssue(
                        title: "Overshoot in the step response",
                        detail: String(format: "Average overshoot is %.0f%%. Reduce P slightly or raise D to damp the response.", average),
                        severity: .warning
                    ))
                } else if average < 3, average > 0 {
                    score -= 2
                    issues.append(FlightIssue(
                        title: "Slightly soft response",
                        detail: "Very low overshoot is safe. If the quad feels sluggish you can raise P a little.",
                        severity: .info
                    ))
                }
            }

            let riseTimes = reliableSteps.compactMap(\.riseTimeMs)
            if let average = riseTimes.isEmpty ? nil : riseTimes.reduce(0, +) / Double(riseTimes.count) {
                if average > 70 {
                    score -= min(10, (average - 70) * 0.25)
                    issues.append(FlightIssue(
                        title: "Slow step response",
                        detail: String(format: "The 90%% rise time averages %.0f ms. Check filter delay before adding P.", average),
                        severity: .info
                    ))
                }
            }
        } else if analysis.axes.contains(where: { $0.step != nil }) {
            issues.append(FlightIssue(
                title: "Step response has low confidence",
                detail: "The flight had little deliberate stick movement, so overshoot and rise time were not scored. Fly a few sharp roll and pitch moves for a usable estimate.",
                severity: .info
            ))
        }

        if let balance = analysis.motorBalancePercent {
            if balance > 8 {
                score -= 8
                issues.append(FlightIssue(
                    title: "Motors are working unevenly",
                    detail: String(format: "Motor outputs differ by %.0f%%. Check CG, prop damage and ESC calibration.", balance),
                    severity: .warning
                ))
            }
        }

        if log.corruptFrames > 40 {
            issues.append(FlightIssue(
                title: "Log contains corrupt frames",
                detail: "\(log.corruptFrames) frames were skipped while decoding. This usually means a slow SD card.",
                severity: .info
            ))
        }

        if issues.isEmpty {
            issues.append(FlightIssue(
                title: "Nothing obvious stands out",
                detail: "The spectrum and step response look healthy. Keep flying and compare the next log.",
                severity: .good
            ))
        }

        analysis.issues = issues.sorted { lhs, rhs in
            rank(lhs.severity) > rank(rhs.severity)
        }
        return max(0, min(100, Int(score.rounded())))
    }

    private static func rank(_ severity: FlightIssue.Severity) -> Int {
        switch severity {
        case .critical: return 3
        case .warning: return 2
        case .info: return 1
        case .good: return 0
        }
    }
}
