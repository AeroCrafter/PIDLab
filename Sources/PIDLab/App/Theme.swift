import AppKit
import SwiftUI

enum Theme {
    static let accent = Color(red: 1.00, green: 0.353, blue: 0.122)
    static let mint = Color(red: 0.30, green: 0.82, blue: 0.62)
    static let amber = Color(red: 0.98, green: 0.72, blue: 0.24)
    static let coral = Color(red: 1.00, green: 0.38, blue: 0.35)
    static let axisColors: [Color] = [
        accent,
        Color(red: 0.36, green: 0.68, blue: 1.0),
        Color(red: 0.72, green: 0.60, blue: 1.0)
    ]
    static let ink = Color(red: 0.055, green: 0.055, blue: 0.065)

    static func severityColor(_ severity: FlightIssue.Severity) -> Color {
        switch severity {
        case .good: return mint
        case .info: return Color(red: 0.60, green: 0.74, blue: 0.90)
        case .warning: return amber
        case .critical: return coral
        }
    }

    static func qualityColor(score: Int) -> Color {
        switch score {
        case 80...: return mint
        case 60..<80: return amber
        default: return coral
        }
    }
}

struct GlassPanel<Content: View>: View {
    var padding: CGFloat = 20
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.13), Color.white.opacity(0.04)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: .black.opacity(0.18), radius: 18, y: 10)
    }
}

struct PanelHeader: View {
    let title: String
    var subtitle: String?
    var systemImage: String?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct StatTile: View {
    let label: String
    let value: String
    var detail: String?
    var tint: Color = Theme.accent
    var systemImage: String

    var body: some View {
        GlassPanel(padding: 14) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: systemImage)
                        .font(.system(size: 11, weight: .semibold))
                    Text(label.uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.8)
                }
                .foregroundStyle(.secondary)

                Text(value)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SeverityBadge: View {
    let severity: FlightIssue.Severity

    var body: some View {
        Text(severity.label)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Theme.severityColor(severity).opacity(0.16), in: Capsule())
            .foregroundStyle(Theme.severityColor(severity))
    }
}

struct AxisChip: View {
    let name: String
    let color: Color
    var selected: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(name).font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            Capsule().fill(selected ? color.opacity(0.18) : Color.white.opacity(0.05))
        )
        .overlay(Capsule().strokeBorder(selected ? color.opacity(0.35) : .clear))
        .foregroundStyle(selected ? color : .secondary)
    }
}

extension View {
    func panelPadding() -> some View { padding(28) }
}

func formatSigned(_ value: Double, digits: Int = 1, unit: String = "") -> String {
    let formatted = String(format: "%.\(digits)f", value)
    return unit.isEmpty ? formatted : "\(formatted) \(unit)"
}

/// Terminal-style card for the ready-to-paste Betaflight CLI snippet.
struct CodeBlock: View {
    let text: String
    @State private var copied = false

    private var lines: [String] { text.components(separatedBy: "\n") }

    var body: some View {
        GlassPanel(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    PanelHeader(
                        title: "Paste into Betaflight CLI",
                        subtitle: "Configurator → CLI tab. The final `save` stores and reboots.",
                        systemImage: "terminal"
                    )
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.6))
                            copied = false
                        }
                    } label: {
                        Label(copied ? "Copied" : "Copy CLI", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.accent)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line.isEmpty ? " " : line)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(line.hasPrefix("#") ? Color.secondary : Theme.mint)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(12)
                }
                .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.07))
                )
                .textSelection(.enabled)
            }
        }
    }
}
