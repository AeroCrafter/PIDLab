import Foundation
import SwiftUI

struct LogEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var fileName: String
    var storedFileName: String
    var importedAt = Date()
    var metadata: LogMetadata
    var isDemo: Bool = false
}

struct LoadedLog {
    var entry: LogEntry
    var log: FlightLogData
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var entries: [LogEntry] = []
    @Published var selectedID: UUID?
    @Published private(set) var loaded: LoadedLog?
    @Published private(set) var analysis: FlightAnalysis?
    @Published var isWorking = false
    @Published var workingLabel = ""
    @Published var errorMessage: String?

    @Published var tunerSuggestions: [TuningSuggestion] = []
    @Published var tunerSummary = ""
    @Published var tunerCLI = ""
    @Published var tunerSource: TunerSource?
    @Published var isTuning = false
    @Published var tunerError: String?

    private let fileManager = FileManager.default

    var supportDirectory: URL {
        fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PIDLab", isDirectory: true)
    }

    var logsDirectory: URL {
        supportDirectory.appendingPathComponent("Logs", isDirectory: true)
    }

    private var libraryURL: URL {
        supportDirectory.appendingPathComponent("library.json")
    }

    init() {
        loadLibrary()
        if CommandLine.arguments.contains("--demo") {
            loadDemo()
            return
        }
        if let first = entries.first {
            selectedID = first.id
            Task { await loadEntry(first) }
        }
    }

    // MARK: - Importing

    func importLog(from url: URL) {
        Task { await performImport(url) }
    }

    private func performImport(_ url: URL) async {
        isWorking = true
        workingLabel = "Reading \(url.lastPathComponent)…"
        errorMessage = nil
        defer { isWorking = false; workingLabel = "" }

        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        do {
            try ensureDirectories()

            let id = UUID()
            let ext = url.pathExtension.isEmpty ? "bbl" : url.pathExtension
            let storedName = "\(id.uuidString).\(ext.lowercased())"
            let destination = logsDirectory.appendingPathComponent(storedName)

            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: url, to: destination)

            workingLabel = "Decoding frames…"
            let parsed = try await Task.detached(priority: .userInitiated) {
                try BlackboxParser.parse(url: destination)
            }.value

            workingLabel = "Analysing spectrum…"
            let analysis = await Task.detached(priority: .userInitiated) {
                FlightAnalyzer.analyze(log: parsed.log)
            }.value

            let metadata = LogMetadata.make(header: parsed.header, log: parsed.log, fileName: url.lastPathComponent)
            let entry = LogEntry(
                id: id,
                fileName: url.lastPathComponent,
                storedFileName: storedName,
                metadata: metadata
            )

            entries.insert(entry, at: 0)
            saveLibrary()
            selectedID = entry.id
            loaded = LoadedLog(entry: entry, log: parsed.log)
            self.analysis = analysis
            tunerSuggestions = []
            tunerSummary = ""
            tunerSource = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadDemo() {
        Task {
            isWorking = true
            workingLabel = "Building demo flight…"
            defer { isWorking = false; workingLabel = "" }

            let demo = DemoLogFactory.make()
            let analysis = await Task.detached(priority: .userInitiated) {
                FlightAnalyzer.analyze(log: demo.log)
            }.value

            let entry = LogEntry(
                id: UUID(),
                fileName: "PIDLab demo flight",
                storedFileName: "",
                metadata: demo.metadata,
                isDemo: true
            )
            entries.removeAll { $0.isDemo }
            entries.insert(entry, at: 0)
            selectedID = entry.id
            loaded = LoadedLog(entry: entry, log: demo.log)
            self.analysis = analysis
            tunerSuggestions = []
            tunerSummary = ""
            tunerSource = nil
        }
    }

    // MARK: - Selection

    func select(_ id: UUID?) {
        guard let id else {
            selectedID = nil
            loaded = nil
            analysis = nil
            return
        }
        guard id != loaded?.entry.id else { return }
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        selectedID = id
        Task { await loadEntry(entry) }
    }

    private func loadEntry(_ entry: LogEntry) async {
        isWorking = true
        workingLabel = "Loading \(entry.fileName)…"
        defer { isWorking = false; workingLabel = "" }
        errorMessage = nil

        if entry.isDemo {
            loadDemoIfSelected(entry)
            return
        }

        let url = logsDirectory.appendingPathComponent(entry.storedFileName)
        do {
            let parsed = try await Task.detached(priority: .userInitiated) {
                try BlackboxParser.parse(url: url)
            }.value
            let analysis = await Task.detached(priority: .userInitiated) {
                FlightAnalyzer.analyze(log: parsed.log)
            }.value
            loaded = LoadedLog(entry: entry, log: parsed.log)
            self.analysis = analysis
            tunerSuggestions = []
            tunerSummary = ""
            tunerSource = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadDemoIfSelected(_ entry: LogEntry) {
        let demo = DemoLogFactory.make()
        loaded = LoadedLog(entry: entry, log: demo.log)
        analysis = FlightAnalyzer.analyze(log: demo.log)
    }

    func delete(_ entry: LogEntry) {
        entries.removeAll { $0.id == entry.id }
        if !entry.storedFileName.isEmpty {
            let url = logsDirectory.appendingPathComponent(entry.storedFileName)
            try? fileManager.removeItem(at: url)
        }
        if loaded?.entry.id == entry.id {
            loaded = nil
            analysis = nil
            selectedID = entries.first?.id
            if let first = entries.first {
                Task { await loadEntry(first) }
            }
        }
        saveLibrary()
    }

    // MARK: - Persistence

    private func ensureDirectories() throws {
        try fileManager.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
    }

    private func loadLibrary() {
        guard let data = try? Data(contentsOf: libraryURL) else { return }
        let stored = (try? JSONDecoder().decode([LogEntry].self, from: data)) ?? []
        // Demo flights are regenerated on demand and never persisted.
        entries = stored.filter { !$0.isDemo }
    }

    private func saveLibrary() {
        do {
            try ensureDirectories()
            let data = try JSONEncoder().encode(entries)
            try data.write(to: libraryURL, options: .atomic)
        } catch {
            errorMessage = "Could not save the log library: \(error.localizedDescription)"
        }
    }

    // MARK: - AI tuner

    func requestTuning(style: FlyingStyle, config: TunerConfig, apiKey: String) async {
        guard let loaded, let analysis else { return }
        isTuning = true
        tunerError = nil
        defer { isTuning = false }

        let context = TuningContext(
            metadata: loaded.entry.metadata,
            analysis: analysis,
            style: style
        )

        if apiKey.trimmingCharacters(in: .whitespaces).isEmpty {
            let local = LocalTuner.suggest(context: context)
            apply(local, source: .local)
            tunerError = "No API key saved, so PID Lab used its built-in rules. Add a key for AI reasoning."
            return
        }

        do {
            let output = try await TunerService.requestSuggestions(
                context: context,
                config: config,
                apiKey: apiKey
            )
            apply(output, source: .ai)
        } catch {
            let fallback = LocalTuner.suggest(context: context)
            apply(fallback, source: .local)
            tunerError = "The model request failed (\(error.localizedDescription)). Showing local rules instead."
        }
    }

    private func apply(_ output: TunerOutput, source: TunerSource) {
        tunerSuggestions = output.suggestions
        tunerSummary = output.summary
        tunerCLI = output.cliText
        tunerSource = source
    }

    /// Fills the tuner with deterministic suggestions, used for previews and
    /// screenshots when no API key is configured.
    func previewLocalSuggestions() {
        guard let loaded, let analysis, tunerSuggestions.isEmpty else { return }
        let output = LocalTuner.suggest(
            context: TuningContext(metadata: loaded.entry.metadata, analysis: analysis, style: .balanced)
        )
        apply(output, source: .local)
    }
}

enum FlyingStyle: String, CaseIterable, Identifiable, Codable {
    case smooth = "Smooth"
    case balanced = "Balanced"
    case sharp = "Sharp"

    var id: String { rawValue }

    var guidance: String {
        switch self {
        case .smooth: return "Prefer stability, low noise and gentle response over snappiness."
        case .balanced: return "Keep the tune neutral: quick response with a small, controlled overshoot."
        case .sharp: return "Prefer a locked-in, snappy feel while keeping motors and gyro safely under control."
        }
    }
}
