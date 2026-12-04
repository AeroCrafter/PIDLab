import Charts
import SwiftUI

enum AnalysisMode: String, CaseIterable, Identifiable {
    case spectrum = "Spectrum"
    case step = "Step response"
    case motors = "Motors"

    var id: String { rawValue }
}

struct AnalyzerView: View {
    @EnvironmentObject private var model: AppModel
    var openTuner: () -> Void

    @State private var mode: AnalysisMode = .spectrum
    @State private var axisIndex = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                if let analysis = model.analysis, let loaded = model.loaded {
                    controls(analysis)
                    chartPanel(analysis)
                    HStack(alignment: .top, spacing: 16) {
                        issueList(analysis)
                        axisSummary(analysis)
                            .frame(width: 300)
                    }
                    metadataStrip(loaded)
                } else {
                    noLog
                }
            }
            .padding(26)
        }
        .scrollIndicators(.never)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Analyzer")
                .font(.system(size: 28, weight: .bold, design: .rounded))
            Text("Spectrum, step response and motor behaviour from the decoded frames.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private func controls(_ analysis: FlightAnalysis) -> some View {
        HStack(spacing: 14) {
            Picker("Mode", selection: $mode) {
                ForEach(AnalysisMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 320)
            .labelsHidden()

            if mode != .motors {
                HStack(spacing: 6) {
                    ForEach(analysis.axes) { axis in
                        Button {
                            axisIndex = axis.axis.rawValue
                        } label: {
                            AxisChip(
                                name: axis.axis.name,
                                color: Theme.axisColors[axis.axis.rawValue],
                                selected: axisIndex == axis.axis.rawValue
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer()

            Button {
                openTuner()
            } label: {
                Label("Send to AI Tuner", systemImage: "sparkles")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.glass)
        }
    }

    private func chartPanel(_ analysis: FlightAnalysis) -> some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 14) {
                switch mode {
                case .spectrum:
                    spectrumHeader(analysis)
                    spectrumChart(analysis)
                case .step:
                    stepHeader(analysis)
                    stepChart(analysis)
                case .motors:
                    motorHeader()
                    motorChart()
                }
            }
        }
    }

    // MARK: - Spectrum

    private func spectrumHeader(_ analysis: FlightAnalysis) -> some View {
        let axis = analysis.axes.first { $0.axis.rawValue == axisIndex }
        return HStack(alignment: .top) {
            PanelHeader(
                title: "\(AxisName.forIndex(axisIndex)) gyro spectrum",
                subtitle: "Welch averaged · dB relative to 1 °/s",
                systemImage: "waveform"
            )
            Spacer()
            if let noise = axis?.spectrum.highFrequencyRMS {
                Text(String(format: "%.1f °/s above 120 Hz", noise))
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.06), in: Capsule())
            }
        }
    }

    private func spectrumChart(_ analysis: FlightAnalysis) -> some View {
        let axis = analysis.axes.first { $0.axis.rawValue == axisIndex }
        let points = axis?.spectrum.points.filter { $0.frequency >= 20 && $0.frequency <= maxFrequency } ?? []
        let levels = points.map(\.levelDB)
        let top = (levels.max() ?? -20) + 6
        let bottom = max((levels.min() ?? -80) - 4, -95)

        return VStack(alignment: .leading, spacing: 10) {
            Chart {
                ForEach(points) { point in
                    AreaMark(
                        x: .value("Frequency", point.frequency),
                        yStart: .value("Base", bottom),
                        yEnd: .value("Level", point.levelDB)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Theme.accent.opacity(0.16), Theme.accent.opacity(0.01)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.monotone)

                    LineMark(
                        x: .value("Frequency", point.frequency),
                        y: .value("Level", point.levelDB)
                    )
                    .foregroundStyle(Theme.accent)
                    .lineStyle(StrokeStyle(lineWidth: 1.4))
                    .interpolationMethod(.monotone)
                }

                if let peaks = axis?.spectrum.peaks {
                    ForEach(peaks) { peak in
                        PointMark(
                            x: .value("Frequency", peak.frequency),
                            y: .value("Level", peak.levelDB)
                        )
                        .symbolSize(24)
                        .foregroundStyle(Theme.amber)
                        .annotation(position: .top, spacing: 2) {
                            Text(String(format: "%.0f Hz", peak.frequency))
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Theme.amber)
                        }
                    }
                }
            }
            .chartXScale(domain: 20...maxFrequency, type: .log)
            .chartYScale(domain: bottom...top)
            .chartXAxisLabel("Frequency (Hz, log scale)")
            .chartYAxisLabel("Level (dB re 1 °/s)")
            .chartXAxis {
                AxisMarks(values: [20, 50, 100, 200, 500, 1000].filter { $0 <= maxFrequency })
            }
            .frame(height: 300)

            peakChips(axis)
        }
    }

    private var maxFrequency: Double {
        min(1000, (model.loaded?.log.sampleRate ?? 1000) / 2)
    }

    private func peakChips(_ axis: AxisAnalysis?) -> some View {
        HStack(spacing: 8) {
            if let peaks = axis?.spectrum.peaks, !peaks.isEmpty {
                ForEach(peaks) { peak in
                    HStack(spacing: 5) {
                        Circle().fill(Theme.amber).frame(width: 6, height: 6)
                        Text(String(format: "%.0f Hz · %.0f dB above floor", peak.frequency, peak.prominenceDB))
                            .font(.system(size: 10, weight: .medium))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.05), in: Capsule())
                }
            } else {
                Text("No significant peaks in the analysed band.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            if let knee = axis?.spectrum.noiseKneeHz {
                HStack(spacing: 5) {
                    Circle().fill(Theme.accent).frame(width: 6, height: 6)
                    Text(String(format: "Broadband noise rises from %.0f Hz — keep the gyro lowpass just below this.", knee))
                        .font(.system(size: 10, weight: .medium))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.05), in: Capsule())
            }
            Spacer()
        }
    }

    // MARK: - Step

    private func stepHeader(_ analysis: FlightAnalysis) -> some View {
        let axis = analysis.axes.first { $0.axis.rawValue == axisIndex }
        return HStack(alignment: .top) {
            PanelHeader(
                title: "\(AxisName.forIndex(axisIndex)) step response",
                subtitle: "Wiener deconvolution of setpoint against gyro",
                systemImage: "arrow.up.right"
            )
            Spacer()
            if let step = axis?.step {
                HStack(spacing: 8) {
                    metricPill("Rise", step.riseTimeMs.map { String(format: "%.0f ms", $0) } ?? "—")
                    metricPill("Overshoot", step.overshootPercent.map { String(format: "%.0f%%", $0) } ?? "—")
                    metricPill("Delay", step.latencyMs.map { String(format: "%.0f ms", $0) } ?? "—")
                }
            }
        }
    }

    private func metricPill(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased())
                .font(.system(size: 8, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func stepChart(_ analysis: FlightAnalysis) -> some View {
        let axis = analysis.axes.first { $0.axis.rawValue == axisIndex }
        let points = axis?.step?.points ?? []

        return VStack(alignment: .leading, spacing: 10) {
            if points.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "waveform.badge.exclamationmark")
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary)
                    Text("This log has no usable setpoint data for this axis.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 280)
            } else {
                Chart {
                    ForEach(points) { point in
                        AreaMark(
                            x: .value("Time", point.timeMs),
                            y: .value("Response", point.value)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Theme.axisColors[axisIndex].opacity(0.25), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .interpolationMethod(.catmullRom)

                        LineMark(
                            x: .value("Time", point.timeMs),
                            y: .value("Response", point.value)
                        )
                        .foregroundStyle(Theme.axisColors[axisIndex])
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.catmullRom)
                    }

                    RuleMark(y: .value("Ideal", 1.0))
                        .foregroundStyle(Color.white.opacity(0.18))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 5]))

                    RuleMark(x: .value("Settle", 100))
                        .foregroundStyle(Color.white.opacity(0.12))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 5]))
                }
                .chartXScale(domain: 0...250)
                .chartYScale(domain: 0...1.8)
                .chartXAxisLabel("Time after stick input (ms)")
                .chartYAxisLabel("Normalised rate")
                .frame(height: 300)
            }

            if axis?.step?.isReliable == false {
                Label("Low confidence: the flight did not contain enough stick movement.", systemImage: "info.circle")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Motors

    private func motorHeader() -> some View {
        HStack {
            PanelHeader(
                title: "Motor outputs",
                subtitle: "Normalised throttle per motor over the whole flight",
                systemImage: "circle.hexagongrid"
            )
            Spacer()
            if let balance = model.analysis?.motorBalancePercent {
                Text(String(format: "%.1f%% spread", balance))
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.06), in: Capsule())
            }
        }
    }

    private func motorChart() -> some View {
        let points = motorPoints()
        return VStack(alignment: .leading, spacing: 10) {
            if points.isEmpty {
                Text("This log does not contain motor output data.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 280)
            } else {
                Chart {
                    ForEach(points) { point in
                        LineMark(
                            x: .value("Time", point.time),
                            y: .value("Output", point.value)
                        )
                        .foregroundStyle(by: .value("Motor", point.motor))
                        .lineStyle(StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    }
                }
                .chartForegroundStyleScale([
                    "M1": Theme.axisColors[0],
                    "M2": Theme.axisColors[1],
                    "M3": Theme.axisColors[2],
                    "M4": Theme.mint
                ])
                .chartXAxisLabel("Flight time (s)")
                .chartYAxisLabel("Output (%)")
                .chartLegend(position: .bottom, spacing: 10)
                .frame(height: 300)
            }
        }
    }

    private struct MotorPoint: Identifiable {
        var id: String { "\(motor)-\(index)" }
        var index: Int
        var motor: String
        var time: Double
        var value: Double
    }

    private func motorPoints() -> [MotorPoint] {
        guard let log = model.loaded?.log, log.hasMotors, log.motors[0].count > 10 else { return [] }
        let count = log.time.count
        let step = max(1, count / 700)
        var result: [MotorPoint] = []
        for motor in 0..<4 {
            for index in stride(from: 0, to: count, by: step) {
                let raw = log.motors[motor][index]
                let percent = max(0, min(100, (raw - 1000) / 10))
                result.append(MotorPoint(
                    index: index,
                    motor: "M\(motor + 1)",
                    time: log.time[index],
                    value: percent
                ))
            }
        }
        return result
    }

    // MARK: - Issues

    private func issueList(_ analysis: FlightAnalysis) -> some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                PanelHeader(title: "Findings", subtitle: "\(analysis.issues.count) item(s) from the analysis engine", systemImage: "list.bullet.clipboard")

                ForEach(analysis.issues) { issue in
                    HStack(alignment: .top, spacing: 10) {
                        Circle()
                            .fill(Theme.severityColor(issue.severity))
                            .frame(width: 7, height: 7)
                            .padding(.top, 4)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 7) {
                                Text(issue.title)
                                    .font(.system(size: 12, weight: .medium))
                                SeverityBadge(severity: issue.severity)
                            }
                            Text(issue.detail)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }

    private func axisSummary(_ analysis: FlightAnalysis) -> some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                PanelHeader(title: "Axis metrics", systemImage: "ruler")

                ForEach(analysis.axes) { axis in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Circle().fill(Theme.axisColors[axis.axis.rawValue]).frame(width: 6, height: 6)
                            Text(axis.axis.name)
                                .font(.system(size: 11, weight: .semibold))
                            Spacer()
                            Text(String(format: "%.0f dB floor", axis.noiseFloorDB))
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 12) {
                            metric("RMS", String(format: "%.1f °/s", axis.rmsGyro))
                            metric("HF noise", String(format: "%.1f °/s", axis.spectrum.highFrequencyRMS))
                            if let peak = axis.topPeak {
                                metric("Peak", String(format: "%.0f Hz", peak.frequency))
                            }
                        }
                        if let step = axis.step {
                            HStack(spacing: 12) {
                                metric("Rise", step.riseTimeMs.map { String(format: "%.0f ms", $0) } ?? "—")
                                metric("Overshoot", step.overshootPercent.map { String(format: "%.0f%%", $0) } ?? "—")
                                if step.isReliable == false {
                                    Text("low confidence")
                                        .font(.system(size: 8.5))
                                        .foregroundStyle(Theme.amber)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    Divider().overlay(Color.white.opacity(0.05))
                }

                Button {
                    openTuner()
                } label: {
                    Label("Open tuner", systemImage: "sparkles")
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 8.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 10.5, weight: .medium))
        }
    }

    private func metadataStrip(_ loaded: LoadedLog) -> some View {
        HStack(spacing: 18) {
            stripItem("FILE", loaded.entry.fileName)
            stripItem("FIRMWARE", "\(loaded.entry.metadata.firmware) \(loaded.entry.metadata.firmwareVersion)")
            stripItem("SAMPLE RATE", loaded.entry.metadata.frameRateLabel)
            stripItem("FRAMES", loaded.entry.metadata.frameCount.formatted())
            stripItem("GYRO FIELD", loaded.log.gyroFieldName)
            stripItem("CORRUPT", "\(loaded.log.corruptFrames)")
            Spacer()
        }
        .padding(.vertical, 4)
    }

    private func stripItem(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var noLog: some View {
        GlassPanel(padding: 30) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Nothing to analyse yet")
                    .font(.system(size: 15, weight: .semibold))
                Text("Import a blackbox log from the Overview tab, or open the demo flight.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button("Open demo flight") { model.loadDemo() }
                    .buttonStyle(.glass)
                    .padding(.top, 4)
            }
        }
    }
}

enum AxisName {
    static func forIndex(_ index: Int) -> String {
        switch index {
        case 0: return "Roll"
        case 1: return "Pitch"
        default: return "Yaw"
        }
    }
}
