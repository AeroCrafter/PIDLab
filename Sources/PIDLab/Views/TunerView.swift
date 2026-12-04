import AppKit
import SwiftUI

struct TunerView: View {
    @EnvironmentObject private var model: AppModel

    @State private var config = TunerConfig.load()
    @State private var apiKey = Keychain.read()
    @State private var showKey = false
    @State private var style: FlyingStyle = .balanced
    @State private var showAdvanced = false
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 16) {
                        contextPanel
                        configPanel
                    }

                    VStack(spacing: 16) {
                        tunePanel
                        guardrailPanel
                    }
                    .frame(width: 300)
                }

                // What to change on the left, the pasteable commands on the right.
                HStack(alignment: .top, spacing: 16) {
                    resultsPanel
                    if !model.tunerCLI.isEmpty {
                        CodeBlock(text: model.tunerCLI)
                            .frame(minWidth: 340, maxWidth: 460)
                    }
                }
            }
            .padding(26)
        }
        .scrollIndicators(.never)
        .onAppear { apiKey = Keychain.read() }
        .onChange(of: config) { _, newValue in newValue.save() }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text("AI Tuner")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                Text("Turn the measurements into a short, reviewable list of changes.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let source = model.tunerSource {
                HStack(spacing: 5) {
                    Image(systemName: source == .ai ? "sparkles" : "function")
                        .font(.system(size: 9, weight: .semibold))
                    Text(source == .ai ? "AI generated" : "Local rules")
                        .font(.system(size: 10, weight: .semibold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Theme.accent.opacity(0.14), in: Capsule())
                .foregroundStyle(Theme.accent)
            }
        }
    }

    private var contextPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 14) {
                PanelHeader(
                    title: "What the tuner sees",
                    subtitle: model.loaded.map { "\($0.entry.metadata.craftName) · \($0.entry.metadata.formattedDuration) · score \(model.analysis?.score ?? 0)/100" } ?? "No log loaded",
                    systemImage: "doc.text.magnifyingglass"
                )

                if let analysis = model.analysis, let loaded = model.loaded {
                    HStack(spacing: 10) {
                        contextChip("Score", "\(analysis.score)")
                        contextChip("Noise", analysis.noiseLabel)
                        contextChip("Prop wash", analysis.propWashLabel)
                        contextChip("Overshoot", analysis.averageOvershoot.map { String(format: "%.0f%%", $0) } ?? "—")
                        contextChip("Rise", analysis.averageRiseTime.map { String(format: "%.0f ms", $0) } ?? "—")
                        Spacer()
                    }

                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("PIDs")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text("R \(loaded.entry.metadata.rollPid.display)")
                            Text("P \(loaded.entry.metadata.pitchPid.display)")
                            Text("Y \(loaded.entry.metadata.yawPid.display)")
                        }
                        .font(.system(size: 10, design: .monospaced))

                        VStack(alignment: .leading, spacing: 4) {
                            Text("FILTERS")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text("Gyro LP \(loaded.entry.metadata.filters.gyroLowpassHz) Hz")
                            Text("D-term LP \(loaded.entry.metadata.filters.dTermLowpassHz) Hz")
                            Text("Dyn notch \(loaded.entry.metadata.filters.dynamicNotchMinHz)–\(loaded.entry.metadata.filters.dynamicNotchMaxHz) Hz")
                        }
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)

                        Spacer()
                    }

                    Divider().overlay(Color.white.opacity(0.05))

                    HStack {
                        Text("Flying style")
                            .font(.system(size: 10, weight: .medium))
                        Picker("Flying style", selection: $style) {
                            ForEach(FlyingStyle.allCases) { style in
                                Text(style.rawValue).tag(style)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 220)
                    }

                    Text(style.guidance)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)

                    HStack {
                        Button {
                            Task {
                                await model.requestTuning(style: style, config: config, apiKey: apiKey)
                            }
                        } label: {
                            if model.isTuning {
                                HStack(spacing: 7) {
                                    ProgressView().controlSize(.small)
                                    Text("Thinking…")
                                }
                            } else {
                                Label("Generate suggestions", systemImage: "sparkles")
                            }
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accent)
                        .disabled(model.isTuning || model.analysis == nil)

                        if model.analysis == nil {
                            Text("Import a log first.")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("Import a blackbox log, then the analysis summary will appear here.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func contextChip(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var configPanel: some View {
        GlassPanel(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { showAdvanced.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "key.horizontal")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.accent)
                        Text("Model connection")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(apiKey.isEmpty ? "Local rules" : "Connected")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(apiKey.isEmpty ? Theme.amber : Theme.mint)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showAdvanced ? 180 : 0))
                    }
                }
                .buttonStyle(.plain)

                if showAdvanced {
                    VStack(spacing: 10) {
                        HStack {
                            Text("API base URL")
                                .font(.system(size: 10))
                                .frame(width: 90, alignment: .leading)
                            TextField("https://api.openai.com/v1", text: $config.baseURL)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                        }
                        HStack {
                            Text("Model")
                                .font(.system(size: 10))
                                .frame(width: 90, alignment: .leading)
                            TextField("gpt-4o-mini", text: $config.model)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                        }
                        HStack {
                            Text("API key")
                                .font(.system(size: 10))
                                .frame(width: 90, alignment: .leading)
                            Group {
                                if showKey {
                                    TextField("sk-…", text: $apiKey)
                                } else {
                                    SecureField("sk-…", text: $apiKey)
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            Button {
                                showKey.toggle()
                            } label: {
                                Image(systemName: showKey ? "eye.slash" : "eye")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("Stored in your macOS Keychain. The log itself is never uploaded; only the compact analysis JSON is sent.")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("Save key") {
                                Keychain.save(apiKey)
                            }
                            .buttonStyle(.glass)
                            .disabled(apiKey.isEmpty)
                        }
                    }
                }
            }
            .onChange(of: apiKey) { _, newValue in Keychain.save(newValue) }
        }
    }

    private var resultsPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    PanelHeader(
                        title: "Suggestions",
                        subtitle: model.tunerSource.map { "Source: \($0.rawValue)" } ?? "Not generated yet",
                        systemImage: "wand.and.stars"
                    )
                    Spacer()
                    if !model.tunerSuggestions.isEmpty {
                        Button {
                            copySuggestions()
                        } label: {
                            Label(copied ? "Copied" : "Copy summary", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .buttonStyle(.glass)
                    }
                }

                if let error = model.tunerError {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(Theme.amber)
                        Text(error)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .background(Theme.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if model.tunerSuggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No suggestions yet.")
                            .font(.system(size: 12, weight: .medium))
                        Text("Generate from the current log. Without an API key, PID Lab still produces deterministic suggestions from the measured spectrum and step response.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 8)
                } else {
                    if !model.tunerSummary.isEmpty {
                        Text(model.tunerSummary)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(spacing: 8) {
                        ForEach(model.tunerSuggestions) { suggestion in
                            suggestionRow(suggestion)
                        }
                    }
                }
            }
        }
    }

    private func suggestionRow(_ suggestion: TuningSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(suggestion.name)
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Text(suggestion.from)
                        .foregroundStyle(.secondary)
                        .strikethrough(false)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                    Text(suggestion.to)
                        .foregroundStyle(Theme.accent)
                }
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                if let confidence = suggestion.confidence {
                    Text(confidence.uppercased())
                        .font(.system(size: 8, weight: .bold))
                        .tracking(0.5)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.06), in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }

            Text(suggestion.reason)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.05))
        )
    }

    private var tunePanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                PanelHeader(title: "Apply order", subtitle: "Suggested workflow", systemImage: "list.number")

                step(1, "Change one group at a time", "Filters first, then P, then D.")
                step(2, "Paste the CLI block", "Copy the commands, paste them in the CLI tab, type save.")
                step(3, "Fly the same test again", "Same rates and stick moves, then compare the new log.")
            }
        }
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(number)")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .frame(width: 17, height: 17)
                .background(Theme.accent.opacity(0.15), in: Circle())
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                Text(detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var guardrailPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                PanelHeader(title: "Guardrails", systemImage: "shield.lefthalf.filled")

                bullet("A suggestion is a hypothesis, not a guarantee.")
                bullet("Keep changes inside Betaflight's normal ranges.")
                bullet("If motors get hot or the quad feels worse, revert immediately.")
                bullet("The model only sees summary numbers, never your video or location.")

                Divider().overlay(Color.white.opacity(0.05))

                Button {
                    exportSuggestions()
                } label: {
                    Label("Export JSON", systemImage: "square.and.arrow.up")
                        .font(.system(size: 10, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(model.tunerSuggestions.isEmpty)
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Circle().fill(Theme.accent.opacity(0.7)).frame(width: 4, height: 4).padding(.top, 5)
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Actions

    private func copySuggestions() {
        let lines = model.tunerSuggestions.map { suggestion in
            "\(suggestion.name): \(suggestion.from) -> \(suggestion.to)   // \(suggestion.reason)"
        }
        let text = ([model.tunerSummary] + lines).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }

    private func exportSuggestions() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "pidlab-suggestions.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        var payload: [String: Any] = [
            "generated_at": ISO8601DateFormatter().string(from: Date()),
            "source": model.tunerSource?.rawValue ?? "unknown",
            "summary": model.tunerSummary,
            "suggestions": model.tunerSuggestions.map { suggestion -> [String: Any] in
                [
                    "name": suggestion.name,
                    "from": suggestion.from,
                    "to": suggestion.to,
                    "reason": suggestion.reason,
                    "confidence": suggestion.confidence ?? ""
                ]
            }
        ]
        if let meta = model.loaded?.entry.metadata {
            payload["craft"] = meta.craftName
            payload["firmware"] = "\(meta.firmware) \(meta.firmwareVersion)"
            payload["pids"] = [
                "roll": [meta.rollPid.p, meta.rollPid.i, meta.rollPid.d],
                "pitch": [meta.pitchPid.p, meta.pitchPid.i, meta.pitchPid.d],
                "yaw": [meta.yawPid.p, meta.yawPid.i, meta.yawPid.d]
            ]
        }

        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url)
        }
    }
}
