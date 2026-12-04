import Charts
import SwiftUI
import UniformTypeIdentifiers

struct OverviewView: View {
    @EnvironmentObject private var model: AppModel
    var openAnalyzer: () -> Void
    var openTuner: () -> Void

    @State private var showImporter = false
    @State private var isDropTargeted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header

                if let loaded = model.loaded, let analysis = model.analysis {
                    statRow(analysis)
                    HStack(alignment: .top, spacing: 16) {
                        stepPanel(analysis)
                        issuesPanel(analysis)
                            .frame(width: 320)
                    }
                    HStack(alignment: .top, spacing: 16) {
                        libraryPanel
                        hardwarePanel(loaded)
                            .frame(width: 320)
                    }
                } else {
                    emptyState
                }
            }
            .padding(20)
        }
        .scrollIndicators(.never)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .background(Theme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(14)
                    .allowsHitTesting(false)
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: Self.blackboxTypes,
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                model.importLog(from: url)
            }
        }
    }

    private static var blackboxTypes: [UTType] {
        let types = ["bbl", "bfl", "bin", "txt"].compactMap { UTType(filenameExtension: $0) }
        return types.isEmpty ? [.data] : types
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Flight briefing")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                HStack(spacing: 8) {
                    if let loaded = model.loaded {
                        Text(loaded.entry.metadata.craftName)
                        Text("·")
                        Text(loaded.entry.metadata.firmware)
                        Text("·")
                        Text(loaded.entry.metadata.formattedDuration)
                        if loaded.entry.isDemo {
                            Text("DEMO")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.amber.opacity(0.18), in: Capsule())
                                .foregroundStyle(Theme.amber)
                        }
                    } else {
                        Text("Import a Betaflight blackbox log to see noise, step response and tuning hints.")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 10) {
                Button {
                    showImporter = true
                } label: {
                    Label("Import log", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accent)

                if model.loaded != nil {
                    Button {
                        openAnalyzer()
                    } label: {
                        Label("Open analyzer", systemImage: "waveform.path.ecg")
                    }
                    .buttonStyle(.glass)
                }
            }
        }
    }

    // MARK: - Stats

    private func statRow(_ analysis: FlightAnalysis) -> some View {
        HStack(spacing: 12) {
            StatTile(
                label: "Flight score",
                value: "\(analysis.score)",
                detail: scoreDetail(analysis.score),
                tint: Theme.qualityColor(score: analysis.score),
                systemImage: "gauge.with.dots.needle.67percent"
            )
            StatTile(
                label: "Gyro noise",
                value: analysis.noiseLabel,
                detail: String(
                    format: "%.1f °/s above 120 Hz",
                    analysis.axes.map(\.spectrum.highFrequencyRMS).max() ?? 0
                ),
                tint: noiseColor(analysis.noiseLabel),
                systemImage: "waveform"
            )
            StatTile(
                label: "Prop wash",
                value: analysis.propWashLabel,
                detail: propWashDetail(analysis),
                tint: analysis.propWashLabel == "Low" ? Theme.mint : Theme.amber,
                systemImage: "wind"
            )
            StatTile(
                label: "Motor balance",
                value: analysis.motorBalanceLabel,
                detail: analysis.motorBalancePercent.map { String(format: "%.1f%% spread", $0) } ?? "Motors not logged",
                tint: analysis.motorBalanceLabel == "Check" ? Theme.amber : Theme.mint,
                systemImage: "circle.hexagongrid"
            )
        }
    }

    private func scoreDetail(_ score: Int) -> String {
        switch score {
        case 85...: return "Dialled in"
        case 70..<85: return "Solid, small refinements"
        case 55..<70: return "Needs attention"
        default: return "Tune before sending it"
        }
    }

    private func noiseColor(_ label: String) -> Color {
        switch label {
        case "Low": return Theme.mint
        case "Medium": return Theme.amber
        default: return Theme.coral
        }
    }

    private func propWashDetail(_ analysis: FlightAnalysis) -> String {
        let peak = analysis.axes
            .flatMap(\.spectrum.peaks)
            .filter { $0.frequency < 90 }
            .max(by: { $0.prominenceDB < $1.prominenceDB })
        guard let peak else { return "No low frequency peak" }
        return String(format: "%.0f Hz peak · %.0f dB", peak.frequency, peak.prominenceDB)
    }

    // MARK: - Panels

    private func stepPanel(_ analysis: FlightAnalysis) -> some View {
        let axesWithStep = analysis.axes.filter { $0.step?.points.isEmpty == false }
        let lowConfidence = !axesWithStep.isEmpty && axesWithStep.allSatisfy { $0.step?.isReliable == false }

        return GlassPanel(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                PanelHeader(
                    title: "Step response",
                    subtitle: lowConfidence
                        ? "Low confidence — this flight had little deliberate stick movement"
                        : "Measured closed loop response per axis",
                    systemImage: "arrow.up.right"
                )

                if axesWithStep.isEmpty {
                    HStack {
                        Spacer()
                        VStack(spacing: 8) {
                            Image(systemName: "waveform.badge.exclamationmark")
                                .font(.system(size: 22))
                                .foregroundStyle(.secondary)
                            Text("Not enough stick movement in this flight")
                                .font(.system(size: 12, weight: .medium))
                            Text("Fly a few deliberate roll, flip and yaw moves, then analyse again.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .frame(height: 190)
                } else {
                    Chart {
                        ForEach(axesWithStep) { axis in
                            if let step = axis.step {
                                ForEach(step.points) { point in
                                    LineMark(
                                        x: .value("Time", point.timeMs),
                                        y: .value("Response", point.value)
                                    )
                                    .foregroundStyle(by: .value("Axis", axis.axis.name))
                                    .lineStyle(StrokeStyle(
                                        lineWidth: 2,
                                        lineCap: .round,
                                        dash: axis.axis == .roll ? [] : (axis.axis == .pitch ? [7, 5] : [2, 4])
                                    ))
                                    .interpolationMethod(.catmullRom)
                                }
                            }
                        }

                        RuleMark(y: .value("Target", 1.0))
                            .foregroundStyle(Color.white.opacity(0.22))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 5]))
                            .annotation(position: .top, alignment: .trailing) {
                                Text("target")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }

                        RuleMark(x: .value("Reference", 100))
                            .foregroundStyle(Color.white.opacity(0.16))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 5]))
                            .annotation(position: .top, alignment: .leading) {
                                Text("100 ms")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                    }
                    .chartXScale(domain: 0...250)
                    .chartYScale(domain: 0...1.7)
                    .chartXAxisLabel("Time (ms)")
                    .chartForegroundStyleScale([
                        "Roll": Theme.axisColors[0],
                        "Pitch": Theme.axisColors[1],
                        "Yaw": Theme.axisColors[2]
                    ])
                    .chartLegend(position: .bottom, spacing: 10)
                    .frame(height: 168)

                    HStack(spacing: 16) {
                        ForEach(axesWithStep) { axis in
                            stepMetric(axis.axis.name, step: axis.step, color: Theme.axisColors[axis.axis.rawValue])
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    private func stepMetric(_ name: String, step: StepResponseResult?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(color)
            Text(step?.riseTimeMs.map { String(format: "%.0f ms", $0) } ?? "—")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
            Text(step?.overshootPercent.map { String(format: "%.0f%% overshoot", $0) } ?? "no data")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    private func issuesPanel(_ analysis: FlightAnalysis) -> some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    PanelHeader(title: "Detected issues", systemImage: "exclamationmark.triangle")
                    Button {
                        openAnalyzer()
                    } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }

                ForEach(Array(analysis.issues.prefix(4).enumerated()), id: \.element.id) { index, issue in
                    if index > 0 {
                        Divider().overlay(Color.white.opacity(0.05))
                    }
                    HStack(alignment: .top, spacing: 9) {
                        Circle()
                            .fill(Theme.severityColor(issue.severity))
                            .frame(width: 7, height: 7)
                            .padding(.top, 4)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(issue.title)
                                .font(.system(size: 11.5, weight: .medium))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(issue.detail)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 5)
                    if issue.id != analysis.issues.prefix(4).last?.id {
                        Divider().overlay(Color.white.opacity(0.05))
                    }
                }

                if analysis.issues.isEmpty {
                    Text("Nothing significant detected.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Button {
                    openTuner()
                } label: {
                    Label("Ask the tuner", systemImage: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accent)
                .padding(.top, 2)
            }
        }
    }

    private var libraryPanel: some View {
        GlassPanel(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    PanelHeader(title: "Log library", subtitle: "\(model.entries.count) log(s) on this Mac", systemImage: "tray.full")
                    Spacer()
                    Button {
                        showImporter = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.glass)
                }

                if model.entries.isEmpty {
                    HStack(spacing: 8) {
                        Text("No logs yet.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Button("Use demo flight") { model.loadDemo() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.accent)
                    }
                    .padding(.vertical, 6)
                } else {
                    VStack(spacing: 2) {
                        ForEach(model.entries.prefix(6)) { entry in
                            logRow(entry)
                        }
                    }
                }
            }
        }
    }

    private func logRow(_ entry: LogEntry) -> some View {
        Button {
            model.select(entry.id)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: entry.isDemo ? "sparkles" : "doc.text")
                    .font(.system(size: 11))
                    .foregroundStyle(entry.id == model.loaded?.entry.id ? Theme.accent : .secondary)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.fileName)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Text("\(entry.metadata.craftName) · \(entry.metadata.formattedDuration) · \(entry.importedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if entry.id == model.loaded?.entry.id {
                    Text("OPEN")
                        .font(.system(size: 8, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(entry.id == model.loaded?.entry.id ? Theme.accent.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Remove from library", role: .destructive) { model.delete(entry) }
        }
    }

    private func hardwarePanel(_ loaded: LoadedLog) -> some View {
        let meta = loaded.entry.metadata
        return GlassPanel(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                PanelHeader(title: "Current tune", subtitle: "Read from the log header", systemImage: "slider.horizontal.3")

                VStack(spacing: 7) {
                    pidRow("Roll", meta.rollPid, Theme.axisColors[0])
                    pidRow("Pitch", meta.pitchPid, Theme.axisColors[1])
                    pidRow("Yaw", meta.yawPid, Theme.axisColors[2])
                }

                Divider().overlay(Color.white.opacity(0.06))

                VStack(alignment: .leading, spacing: 5) {
                    filterRow("Gyro LP", meta.filters.gyroLowpassHz + " Hz")
                    filterRow("Gyro LP2", meta.filters.gyroLowpass2Hz + " Hz")
                    filterRow("D-term LP", meta.filters.dTermLowpassHz + " Hz")
                    filterRow("Dyn notch", "\(meta.filters.dynamicNotchMinHz)–\(meta.filters.dynamicNotchMaxHz) Hz")
                }
            }
        }
    }

    private func pidRow(_ name: String, _ pid: PidTriplet, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Text(name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 38, alignment: .leading)
            Spacer()
            Text(pid.isEmpty ? "—" : pid.display)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private func filterRow(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 10))
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 16) {
            GlassPanel(padding: 34) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        Image(systemName: "waveform.path.ecg.rectangle")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Drop a blackbox log here")
                                .font(.system(size: 19, weight: .semibold, design: .rounded))
                            Text("PID Lab decodes Betaflight .bbl and .bfl files locally. Nothing is uploaded unless you ask the AI tuner.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            showImporter = true
                        } label: {
                            Label("Choose a log", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accent)

                        Button {
                            model.loadDemo()
                        } label: {
                            Label("Try the demo flight", systemImage: "sparkles")
                        }
                        .buttonStyle(.glass)
                    }

                    HStack(spacing: 10) {
                        featureChip("Gyro spectrum", "waveform")
                        featureChip("Step response", "arrow.up.right")
                        featureChip("AI tuning", "sparkles")
                        featureChip("100% local", "lock")
                    }
                }
            }

            HStack(alignment: .top, spacing: 12) {
                infoCard(
                    title: "How to record a log",
                    body: "In Betaflight Configurator, enable Blackbox, set the logging device to your SD card, arm and fly. Land, power down, then copy the .bbl file."
                )
                infoCard(
                    title: "What you need",
                    body: "Betaflight 4.x logs work best because they include setpoint and motor data. Older Cleanflight logs still decode, but may miss step response."
                )
                infoCard(
                    title: "Stay safe",
                    body: "Every suggestion is a hypothesis. Change one thing at a time, fly, and compare the next log."
                )
            }
        }
    }

    private func featureChip(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 9, weight: .semibold))
            Text(title).font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.05), in: Capsule())
    }

    private func infoCard(title: String, body: String) -> some View {
        GlassPanel(padding: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                Text(body)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Drop handling

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            var url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let nsURL = item as? NSURL {
                url = nsURL as URL
            }
            guard let url else { return }
            Task { @MainActor in
                model.importLog(from: url)
            }
        }
        return true
    }
}
