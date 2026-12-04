import Foundation

/// Headless mode: `PIDLab --analyze path/to/log.bbl`
/// Useful for CI smoke tests and for checking a log without opening the app.
enum CommandLineTool {
    static func runIfRequested() {
        let arguments = CommandLine.arguments
        if arguments.count >= 3, arguments[1] == "--analyze" {
            analyze(path: arguments[2])
        }
        if arguments.count >= 3, arguments[1] == "--tune" {
            tune(path: arguments[2])
        }
        if arguments.count >= 3, arguments[1] == "--import" {
            importLog(path: arguments[2])
        }
        if arguments.count >= 2, arguments[1] == "--selftest" {
            selfTest()
        }
    }

    /// Validates the step response estimator against a known first order system.
    private static func selfTest() {
        let rate = 500.0
        let dt = 1.0 / rate
        let duration = 40.0
        let count = Int(rate * duration)
        var setpoint = [Double](repeating: 0, count: count)
        var gyro = [Double](repeating: 0, count: count)
        let tau = 0.02 // 20 ms time constant → 0–90% rise ≈ 46 ms
        var state = 0.0

        for index in 0..<count {
            let t = Double(index) * dt
            let target = (Int(t / 2) % 2 == 0) ? 200.0 : -200.0
            setpoint[index] = target
            let alpha = dt / (tau + dt)
            state += (target - state) * alpha
            gyro[index] = state
        }

        let result = StepResponseAnalyzer.compute(setpoint: setpoint, gyro: gyro, sampleRate: rate)
        let expectedRise = tau * log(10.0) * 1000
        let rise = result.riseTimeMs
        let overshoot = result.overshootPercent ?? .infinity
        let risePassed = rise.map { abs($0 - expectedRise) / expectedRise <= 0.2 } ?? false
        let overshootPassed = overshoot <= 5

        print(String(format: "step self-test (expected rise ≈ %.0f ms, overshoot ≈ 0%%)", expectedRise))
        print("  rise      : \(rise.map { String(format: "%.1f ms", $0) } ?? "none") \(risePassed ? "OK" : "FAIL")")
        print("  overshoot : \(result.overshootPercent.map { String(format: "%.1f%%", $0) } ?? "none") \(overshootPassed ? "OK" : "FAIL")")
        exit(risePassed && overshootPassed ? 0 : 1)
    }

    /// Adds a log to the app library without opening the UI.
    private static func importLog(path: String) {
        let source = URL(fileURLWithPath: path)
        do {
            let (header, log) = try BlackboxParser.parse(url: source)
            let metadata = LogMetadata.make(header: header, log: log, fileName: source.lastPathComponent)

            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PIDLab", isDirectory: true)
            let logsDirectory = support.appendingPathComponent("Logs", isDirectory: true)
            try FileManager.default.createDirectory(at: logsDirectory, withIntermediateDirectories: true)

            let id = UUID()
            let storedName = "\(id.uuidString).bbl"
            let destination = logsDirectory.appendingPathComponent(storedName)
            try FileManager.default.copyItem(at: source, to: destination)

            let entry = LogEntry(
                id: id,
                fileName: source.lastPathComponent,
                storedFileName: storedName,
                metadata: metadata
            )

            let libraryURL = support.appendingPathComponent("library.json")
            var entries: [LogEntry] = []
            if let data = try? Data(contentsOf: libraryURL) {
                entries = (try? JSONDecoder().decode([LogEntry].self, from: data)) ?? []
            }
            entries.insert(entry, at: 0)

            let data = try JSONEncoder().encode(entries)
            try data.write(to: libraryURL, options: .atomic)

            print("imported \(source.lastPathComponent) → \(metadata.craftName), \(log.sampleCount) frames")
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        exit(0)
    }

    /// Prints the suggested values first, then a pasteable Betaflight CLI block.
    /// `--tune demo` uses the synthetic flight, so it works without a log file.
    private static func tune(path: String) {
        do {
            let metadata: LogMetadata
            let analysis: FlightAnalysis
            let title: String

            if path == "demo" {
                let demo = DemoLogFactory.make()
                metadata = demo.metadata
                analysis = FlightAnalyzer.analyze(log: demo.log)
                title = "synthetic demo flight"
            } else {
                let url = URL(fileURLWithPath: path)
                let (header, log) = try BlackboxParser.parse(url: url)
                metadata = LogMetadata.make(header: header, log: log, fileName: url.lastPathComponent)
                analysis = FlightAnalyzer.analyze(log: log)
                title = "\(url.lastPathComponent) (\(metadata.craftName))"
            }

            let output = LocalTuner.suggest(
                context: TuningContext(metadata: metadata, analysis: analysis, style: .balanced)
            )

            print("PID Lab tuning — \(title)")
            print(output.summary)
            print("")
            for suggestion in output.suggestions {
                print("\(suggestion.name): \(suggestion.from) → \(suggestion.to)")
                print("  \(suggestion.reason)")
            }
            if !output.cliText.isEmpty {
                print("\n---- Betaflight CLI (copy everything below) ----\n")
                print(output.cliText)
            }
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        exit(0)
    }

    private static func analyze(path: String) {
        let url = URL(fileURLWithPath: path)
        do {
            let (header, log) = try BlackboxParser.parse(url: url)
            let metadata = LogMetadata.make(header: header, log: log, fileName: url.lastPathComponent)
            let analysis = FlightAnalyzer.analyze(log: log)

            print("PID Lab headless analysis")
            print("file      : \(url.lastPathComponent)")
            print("craft     : \(metadata.craftName)")
            print("firmware  : \(metadata.firmware) \(metadata.firmwareVersion)")
            print("frames    : \(log.sampleCount) (\(String(format: "%.0f", log.sampleRate)) Hz, \(metadata.formattedDuration))")
            print("corrupt   : \(log.corruptFrames)")
            print("gyro field: \(log.gyroFieldName)")
            print("setpoint  : \(log.hasSetpoint ? "yes" : "no")")
            print("score     : \(analysis.score)/100")
            print("noise     : \(analysis.noiseLabel), prop wash: \(analysis.propWashLabel)")
            for axis in analysis.axes {
                let peak = axis.topPeak.map { String(format: "%.0f Hz @ %.1f dB", $0.frequency, $0.levelDB) } ?? "none"
                let rise = axis.step?.riseTimeMs.map { String(format: "%.1f ms", $0) } ?? "n/a"
                let overshoot = axis.step?.overshootPercent.map { String(format: "%.0f%%", $0) } ?? "n/a"
                let confidence = axis.step?.isReliable == false ? " (low confidence)" : ""
                print(String(
                    format: "%@: rms %.1f °/s, floor %.1f dB, peak %@, rise %@, overshoot %@%@",
                    axis.axis.name, axis.rmsGyro, axis.noiseFloorDB, peak, rise, overshoot, confidence
                ))
            }
            if !analysis.issues.isEmpty {
                print("issues:")
                for issue in analysis.issues {
                    print("  [\(issue.severity.label)] \(issue.title) — \(issue.detail)")
                }
            }
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        exit(0)
    }
}
