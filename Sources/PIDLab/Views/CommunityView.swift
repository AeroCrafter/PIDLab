import AppKit
import SwiftUI

struct CommunityView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openURL) private var openURL

    private let repository = "https://github.com/AeroCrafter/PIDLab"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Community")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                    Text("PID Lab is open source. Logs stay on your Mac; the conversation happens in the open.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                GlassPanel(padding: 26) {
                    HStack(alignment: .center, spacing: 24) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Built in the open")
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                            Text("Source, issues, feature requests and tuning reports all live in one GitHub repository. Star it if PID Lab saved you a set of props.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 10) {
                                Button {
                                    openURL(URL(string: repository)!)
                                } label: {
                                    Label("Open GitHub", systemImage: "arrow.up.right.square")
                                }
                                .buttonStyle(.glassProminent)
                                .tint(Theme.accent)

                                Button {
                                    openURL(URL(string: repository + "/issues/new")!)
                                } label: {
                                    Label("Report an issue", systemImage: "exclamationmark.bubble")
                                }
                                .buttonStyle(.glass)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 54, weight: .ultraLight))
                            .foregroundStyle(Theme.accent.opacity(0.5))
                    }
                }

                HStack(alignment: .top, spacing: 12) {
                    actionCard(
                        icon: "bubble.left.and.bubble.right",
                        title: "Discussions",
                        body: "Share tunes, ask for a second pair of eyes, or post a log summary.",
                        action: "Open discussions",
                        url: repository + "/discussions"
                    )
                    actionCard(
                        icon: "doc.badge.plus",
                        title: "Contribute a log",
                        body: "Help test the parser with unusual firmware, GPS or high resolution logs.",
                        action: "Read the guide",
                        url: repository + "/blob/main/CONTRIBUTING.md"
                    )
                    actionCard(
                        icon: "square.and.arrow.up",
                        title: "Share a summary",
                        body: "Export an anonymised analysis JSON without the raw flight data.",
                        action: "Export report",
                        url: nil
                    )
                }

                GlassPanel {
                    VStack(alignment: .leading, spacing: 14) {
                        PanelHeader(title: "What makes a good report", systemImage: "checkmark.seal")

                        reportRow("Include the firmware version and frame size", "Parser and analysis expectations differ a lot between builds.")
                        reportRow("Attach a log with stick movement", "Hover-only logs cannot produce a meaningful step response.")
                        reportRow("Describe what the quad actually does", "Sound, video or a one-line description beats a score alone.")
                        reportRow("Never upload personal data", "Remove craft names and GPS traces before sharing a raw log.")

                        Divider().overlay(Color.white.opacity(0.06))

                        HStack(spacing: 14) {
                            Label("MIT licensed", systemImage: "scalemass")
                            Label("SwiftUI · macOS 26", systemImage: "swift")
                            Label("Local-first", systemImage: "lock")
                            Spacer()
                            Text("v1.0")
                                .foregroundStyle(.tertiary)
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(26)
        }
        .scrollIndicators(.never)
    }

    private func actionCard(
        icon: String,
        title: String,
        body: String,
        action: String,
        url: String?
    ) -> some View {
        GlassPanel(padding: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.accent)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(body)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    if let url, let link = URL(string: url) {
                        openURL(link)
                    } else {
                        exportReport()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(action)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .font(.system(size: 10, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
            }
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
        }
    }

    private func reportRow(_ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 10))
                .foregroundStyle(Theme.mint)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func exportReport() {
        guard let loaded = model.loaded, let analysis = model.analysis else {
            model.errorMessage = "Import a log first, then you can export a summary."
            return
        }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = "pidlab-report.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let payload: [String: Any] = [
            "tool": "PID Lab",
            "version": "1.0",
            "exported_at": ISO8601DateFormatter().string(from: Date()),
            "craft": loaded.entry.metadata.craftName,
            "firmware": "\(loaded.entry.metadata.firmware) \(loaded.entry.metadata.firmwareVersion)",
            "sample_rate_hz": Int(loaded.entry.metadata.sampleRateHz.rounded()),
            "duration_seconds": Int(loaded.entry.metadata.duration.rounded()),
            "score": analysis.score,
            "noise": analysis.noiseLabel,
            "prop_wash": analysis.propWashLabel,
            "motor_balance_percent": analysis.motorBalancePercent ?? -1,
            "axes": analysis.axes.map { axis -> [String: Any] in
                [
                    "axis": axis.axis.name,
                    "gyro_rms_dps": axis.rmsGyro,
                    "noise_above_120hz_dps": axis.spectrum.highFrequencyRMS,
                    "peaks": axis.spectrum.peaks.map { ["hz": $0.frequency, "db": $0.levelDB] },
                    "rise_ms": axis.step?.riseTimeMs ?? -1,
                    "overshoot_percent": axis.step?.overshootPercent ?? -1
                ]
            },
            "issues": analysis.issues.map { ["title": $0.title, "severity": $0.severity.label] }
        ]

        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url)
        }
    }
}
