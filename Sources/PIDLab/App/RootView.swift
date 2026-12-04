import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case overview = "Overview"
    case analyzer = "Analyzer"
    case tuner = "AI Tuner"
    case tutorials = "Tutorials"
    case community = "Community"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .analyzer: return "waveform.path.ecg"
        case .tuner: return "sparkles"
        case .tutorials: return "book.closed"
        case .community: return "person.3"
        }
    }

    var subtitle: String {
        switch self {
        case .overview: return "Flight briefing"
        case .analyzer: return "Spectrum & step response"
        case .tuner: return "Tuning suggestions"
        case .tutorials: return "Learn the why"
        case .community: return "Share & contribute"
        }
    }
}

struct RootView: View {
    @StateObject private var model = AppModel()
    @State private var section: AppSection? = RootView.launchSection
    @State private var showImporter = false

    /// Allows `--section Analyzer` for screenshots and debugging.
    static var launchSection: AppSection {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--section"), index + 1 < arguments.count else {
            return .overview
        }
        let name = arguments[index + 1].lowercased()
        return AppSection.allCases.first { $0.rawValue.lowercased() == name } ?? .overview
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 208, ideal: 228, max: 260)
        } detail: {
            detail
                .frame(minWidth: 780, minHeight: 620)
                .background(background)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar { toolbarContent }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: Self.blackboxTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { model.importLog(from: url) }
            case .failure(let error):
                model.errorMessage = error.localizedDescription
            }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .overlay(alignment: .bottom) { workingOverlay }
        .environmentObject(model)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .onAppear(perform: sizeWindowForDemo)
    }

    private func sizeWindowForDemo() {
        guard CommandLine.arguments.contains("--demo") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard let window = NSApp.windows.first(where: { $0.isVisible }) else { return }
            window.setContentSize(NSSize(width: 1360, height: 900))
            window.center()
        }
        if CommandLine.arguments.contains("--tuner-preview") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                model.previewLocalSuggestions()
            }
        }
    }

    private static var blackboxTypes: [UTType] {
        let types = ["bbl", "bfl", "bin", "txt"].compactMap { UTType(filenameExtension: $0) }
        return types.isEmpty ? [.data] : types
    }

    private var background: some View {
        LinearGradient(
            colors: [Color(red: 0.075, green: 0.075, blue: 0.09), Color(red: 0.04, green: 0.04, blue: 0.05)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    brandIcon
                    VStack(alignment: .leading, spacing: 1) {
                        Text("PID Lab")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                        Text("Blackbox flight lab")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 18)
                .padding(.horizontal, 16)

                List(selection: $section) {
                    Section {
                        ForEach(AppSection.allCases) { item in
                            Label {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.rawValue)
                                        .font(.system(size: 12, weight: .medium))
                                    Text(item.subtitle)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.tertiary)
                                }
                            } icon: {
                                Image(systemName: item.icon)
                                    .font(.system(size: 12))
                            }
                            .tag(item)
                            .padding(.vertical, 3)
                        }
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }

            Spacer(minLength: 0)

            libraryStatus
        }
        .background(.ultraThinMaterial)
    }

    private var brandIcon: some View {
        Group {
            if let image = Brand.icon {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: 9)
                    .fill(Theme.accent.opacity(0.2))
                    .overlay(
                        Image(systemName: "waveform.path.ecg")
                            .foregroundStyle(Theme.accent)
                    )
            }
        }
        .frame(width: 34, height: 34)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var libraryStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let loaded = model.loaded {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Theme.mint)
                        .frame(width: 6, height: 6)
                    Text(loaded.entry.metadata.craftName)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                }
                Text("\(loaded.entry.metadata.formattedDuration) · \(loaded.entry.metadata.frameRateLabel) · \(loaded.log.sampleCount.formatted()) frames")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text(loaded.log.gyroFieldName)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.tertiary)
            } else {
                Text("No log loaded")
                    .font(.system(size: 11, weight: .medium))
                Text("Import a Betaflight blackbox file to begin.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.07))
        )
        .padding(14)
    }

    @ViewBuilder
    private var detail: some View {
        switch section ?? .overview {
        case .overview:
            OverviewView(openAnalyzer: { section = .analyzer }, openTuner: { section = .tuner })
        case .analyzer:
            AnalyzerView(openTuner: { section = .tuner })
        case .tuner:
            TunerView()
        case .tutorials:
            TutorialsView()
        case .community:
            CommunityView()
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            if let loaded = model.loaded {
                Text(loaded.entry.fileName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 320, alignment: .leading)
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                showImporter = true
            } label: {
                Label("Import log", systemImage: "square.and.arrow.down")
            }
            .help("Import a Betaflight blackbox log")
        }
    }

    @ViewBuilder
    private var workingOverlay: some View {
        if model.isWorking {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(model.workingLabel)
                    .font(.system(size: 11, weight: .medium))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.1)))
            .padding(.bottom, 22)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

enum Brand {
    static var icon: NSImage? {
        guard let url = Bundle.module.url(forResource: "AppIcon-1024", withExtension: "png") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }
}
