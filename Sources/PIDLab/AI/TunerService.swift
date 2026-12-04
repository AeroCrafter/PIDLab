import Foundation

struct TuningSuggestion: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var name: String
    var from: String
    var to: String
    var reason: String
    var confidence: String?
    /// Betaflight CLI commands that apply this change, e.g. `set p_roll = 47`.
    var commands: [String] = []

    enum CodingKeys: String, CodingKey {
        case name, from, to, reason, confidence, commands
    }

    var change: String { "\(from) → \(to)" }
    var cliLine: String { "# \(name): \(from) -> \(to)" }
}

enum TunerSource: String, Sendable {
    case ai = "AI"
    case local = "Local rules"
}

struct TunerConfig: Codable, Sendable, Equatable {
    var baseURL: String = "https://api.openai.com/v1"
    var model: String = "gpt-4o-mini"

    static let storageKey = "tuner-config"

    static func load() -> TunerConfig {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let config = try? JSONDecoder().decode(TunerConfig.self, from: data) else {
            return TunerConfig()
        }
        return config
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

struct TunerOutput: Sendable {
    var summary: String
    var suggestions: [TuningSuggestion]

    /// Ready-to-paste Betaflight CLI snippet: an explanation per change, the
    /// `set` commands and a final `save`.
    var cliText: String {
        let actionable = suggestions.filter { !$0.commands.isEmpty }
        guard !actionable.isEmpty else { return "" }

        var lines = [
            "# PID Lab suggestions — review each change before saving",
            "# Betaflight Configurator → CLI tab"
        ]
        for suggestion in actionable {
            lines.append("")
            lines.append("# \(suggestion.name): \(suggestion.from) -> \(suggestion.to)")
            lines.append(contentsOf: suggestion.commands)
        }
        lines.append("")
        lines.append("save")
        return lines.joined(separator: "\n")
    }
}

struct TuningContext: Sendable {
    var metadata: LogMetadata
    var analysis: FlightAnalysis
    var style: FlyingStyle

    var promptPayload: [String: Any] {
        var axes: [[String: Any]] = []
        for axis in analysis.axes {
            var entry: [String: Any] = [
                "axis": axis.axis.name,
                "gyro_rms_dps": round(axis.rmsGyro * 10) / 10,
                "noise_above_120hz_dps": round(axis.spectrum.highFrequencyRMS * 10) / 10,
                "noise_floor_db": round(axis.noiseFloorDB * 10) / 10,
                "peaks": axis.spectrum.peaks.map {
                    ["hz": round($0.frequency), "db": round($0.levelDB), "prominence_db": round($0.prominenceDB)]
                }
            ]
            if let step = axis.step {
                entry["step_reliable"] = step.isReliable
                entry["step_rise_ms"] = step.riseTimeMs.map { (round($0 * 10) / 10) }
                entry["step_overshoot_percent"] = step.overshootPercent.map { (round($0 * 10) / 10) }
                entry["step_latency_ms"] = step.latencyMs.map { (round($0 * 10) / 10) }
            }
            axes.append(entry)
        }

        var payload: [String: Any] = [
            "craft": metadata.craftName,
            "firmware": "\(metadata.firmware) \(metadata.firmwareVersion)",
            "sample_rate_hz": round(metadata.sampleRateHz),
            "flight_seconds": round(metadata.duration),
            "pids": [
                "roll": [metadata.rollPid.p, metadata.rollPid.i, metadata.rollPid.d],
                "pitch": [metadata.pitchPid.p, metadata.pitchPid.i, metadata.pitchPid.d],
                "yaw": [metadata.yawPid.p, metadata.yawPid.i, metadata.yawPid.d]
            ],
            "filters": [
                "gyro_lowpass_hz": metadata.filters.gyroLowpassHz,
                "gyro_lowpass2_hz": metadata.filters.gyroLowpass2Hz,
                "dterm_lowpass_hz": metadata.filters.dTermLowpassHz,
                "dterm_lowpass2_hz": metadata.filters.dTermLowpass2Hz,
                "dyn_notch_q": metadata.filters.dynamicNotchQ,
                "dyn_notch_min_hz": metadata.filters.dynamicNotchMinHz,
                "dyn_notch_max_hz": metadata.filters.dynamicNotchMaxHz
            ],
            "axes": axes,
            "detected_issues": analysis.issues.map { ["title": $0.title, "severity": $0.severity.label, "detail": $0.detail] },
            "flight_score": analysis.score,
            "riding_style": style.rawValue,
            "riding_style_guidance": style.guidance
        ]
        payload["motor_balance_percent"] = analysis.motorBalancePercent.map { round($0 * 10) / 10 }
        return payload
    }
}

enum TunerError: LocalizedError {
    case invalidURL
    case missingKey
    case http(Int, String)
    case malformedResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "The API base URL is not valid."
        case .missingKey: return "No API key was provided."
        case .http(let code, let body): return "The provider returned HTTP \(code). \(body.prefix(180))"
        case .malformedResponse: return "The model response could not be parsed."
        }
    }
}

enum TunerService {
    static func requestSuggestions(
        context: TuningContext,
        config: TunerConfig,
        apiKey: String
    ) async throws -> TunerOutput {
        guard !apiKey.isEmpty else { throw TunerError.missingKey }

        var base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/chat/completions") else { throw TunerError.invalidURL }

        let systemPrompt = """
        You are an FPV Betaflight tuning assistant. You receive measured statistics from a blackbox log.
        The detection engine has already analysed the data; do not invent numbers.
        Only propose changes to PID gains and filter settings. Prefer small, iterative steps.
        Never recommend disabling filters or setting values outside typical Betaflight ranges.
        Explain why each change follows from the measured evidence.
        Respond with strict JSON only, using this schema:
        {"summary": "one short paragraph", "suggestions": [{"name": "Roll P", "from": "45", "to": "42", "reason": "...", "confidence": "low|medium|high"}]}
        Return at most 6 suggestions.
        """

        let payload = context.promptPayload
        let payloadData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let payloadText = String(decoding: payloadData, as: UTF8.self)

        let body: [String: Any] = [
            "model": config.model,
            "temperature": 0.2,
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": "Flight analysis JSON:\n\(payloadText)"]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TunerError.malformedResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw TunerError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }

        struct Completion: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message
            }
            let choices: [Choice]
        }

        guard let completion = try? JSONDecoder().decode(Completion.self, from: data),
              let content = completion.choices.first?.message.content else {
            throw TunerError.malformedResponse
        }

        guard let jsonStart = content.firstIndex(of: "{"),
              let jsonEnd = content.lastIndex(of: "}") else {
            throw TunerError.malformedResponse
        }
        let jsonText = String(content[jsonStart...jsonEnd])
        guard let jsonData = jsonText.data(using: .utf8) else { throw TunerError.malformedResponse }

        struct ModelResponse: Decodable {
            struct Suggestion: Decodable {
                let name: String
                let from: String?
                let to: String?
                let reason: String?
                let confidence: String?
            }
            let summary: String?
            let suggestions: [Suggestion]
        }

        let decoded = try JSONDecoder().decode(ModelResponse.self, from: jsonData)
        let suggestions = decoded.suggestions.prefix(6).compactMap { suggestion -> TuningSuggestion? in
            guard let to = suggestion.to, !to.isEmpty else { return nil }
            return TuningSuggestion(
                name: suggestion.name,
                from: suggestion.from ?? "—",
                to: to,
                reason: suggestion.reason ?? "",
                confidence: suggestion.confidence,
                commands: BetaflightCLI.infer(name: suggestion.name, to: to)
            )
        }

        return TunerOutput(
            summary: decoded.summary ?? "The model returned \(suggestions.count) changes.",
            suggestions: suggestions
        )
    }
}

/// Maps a human readable suggestion onto Betaflight CLI variable names, so AI
/// answers are pasteable too. Unknown names stay comment-only.
enum BetaflightCLI {
    static func infer(name: String, to: String) -> [String] {
        let key = name.lowercased()
        let numbers = to.split(whereSeparator: { !$0.isNumber && $0 != "-" }).compactMap { Int($0.filter(\.isNumber)) }
        guard let first = numbers.first else { return [] }

        let axes = ["roll", "pitch", "yaw"]
        for axis in axes where key.contains(axis) {
            for (term, variable) in [(" p", "p"), (" d", "d"), (" i", "i")] where key.hasSuffix(term) || key.contains("\(term) gain") {
                return ["set \(variable)_\(axis) = \(first)"]
            }
        }

        if key.contains("dynamic notch") || key.contains("dyn notch") {
            if key.contains("min") { return ["set dyn_notch_min_hz = \(first)"] }
            if key.contains("max") { return ["set dyn_notch_max_hz = \(first)"] }
            if numbers.count >= 2 {
                return ["set dyn_notch_min_hz = \(numbers[0])", "set dyn_notch_max_hz = \(numbers[1])"]
            }
            return []
        }
        if key.contains("d-term lowpass") || key.contains("dterm lowpass") || key.contains("d lowpass") {
            return ["set dterm_lpf1_static_hz = \(first)"]
        }
        if key.contains("gyro lowpass 2") { return ["set gyro_lpf2_static_hz = \(first)"] }
        if key.contains("gyro lowpass") { return ["set gyro_lpf1_static_hz = \(first)"] }
        return []
    }
}

/// Deterministic fallback so the tuner is useful without an API key.
/// Filter advice follows the PID Toolbox workflow: read the resonance peaks and
/// the frequency where broadband noise leaves the control band, then place the
/// notch range and lowpass corners around those measurements. Gain advice only
/// appears when the step response is reliable.
enum LocalTuner {
    static func suggest(context: TuningContext) -> TunerOutput {
        let metadata = context.metadata
        let analysis = context.analysis
        var filters: [TuningSuggestion] = []
        var gains: [TuningSuggestion] = []
        var notes: [String] = []

        func intValue(_ text: String) -> Int? {
            let digits = text.filter(\.isNumber)
            return digits.isEmpty ? nil : Int(digits)
        }
        func rounded10(_ value: Double) -> Int { Int((value / 10).rounded() * 10) }
        func scaled(_ value: Int, _ delta: Double) -> Int { Int((Double(value) * (1 + delta)).rounded()) }

        let worstNoise = analysis.axes.map(\.spectrum.highFrequencyRMS).max() ?? 0
        let notchMin = intValue(metadata.filters.dynamicNotchMinHz)
        let notchMax = intValue(metadata.filters.dynamicNotchMaxHz)

        // 1. Dynamic notch: track the strongest measured resonance.
        if let peak = analysis.axes.flatMap(\.spectrum.peaks)
            .filter({ $0.frequency >= 90 && $0.frequency <= 260 && $0.prominenceDB >= 8 })
            .max(by: { $0.prominenceDB < $1.prominenceDB }) {
            let low = max(60, rounded10(peak.frequency * 0.75))
            let high = min(600, rounded10(peak.frequency * 1.35))
            if low != notchMin || high != notchMax {
                filters.append(TuningSuggestion(
                    name: "Dynamic notch range",
                    from: "\(notchMin.map(String.init) ?? "—")–\(notchMax.map(String.init) ?? "—") Hz",
                    to: "\(low)–\(high) Hz",
                    reason: String(format: "The %.0f Hz resonance stands %.0f dB above its neighbourhood, so the notch only needs to cover that band.", peak.frequency, peak.prominenceDB),
                    confidence: "high",
                    commands: ["set dyn_notch_min_hz = \(low)", "set dyn_notch_max_hz = \(high)"]
                ))
                notes.append("A measured \(Int(peak.frequency)) Hz resonance sets the dynamic notch range.")
            }
        }

        // 2. Gyro lowpass: just below the measured noise knee.
        if let current = intValue(metadata.filters.gyroLowpassHz) {
            let knee = analysis.axes.compactMap(\.spectrum.noiseKneeHz).min()
            var target: Int?
            var reason = ""
            if let knee, knee < Double(current) * 0.9 {
                target = max(80, rounded10(knee * 0.85))
                reason = String(format: "Broadband noise starts climbing at %.0f Hz. A corner at %d Hz keeps the control band and cuts the noise above it.", knee, max(80, rounded10(knee * 0.85)))
            } else if worstNoise > 10 {
                target = max(80, rounded10(Double(current) * 0.85))
                reason = String(format: "Noise above 120 Hz is %.1f °/s RMS, so a slightly lower corner protects the motors.", worstNoise)
            }
            if let target, target < current {
                filters.append(TuningSuggestion(
                    name: "Gyro lowpass 1",
                    from: "\(current) Hz",
                    to: "\(target) Hz",
                    reason: reason,
                    confidence: knee == nil ? "low" : "medium",
                    commands: ["set gyro_lpf1_static_hz = \(target)"]
                ))
                notes.append("The gyro lowpass corner follows the measured noise knee, not a preset.")
            }
        }

        // 3. D-term lowpass when prop wash shows up in the low band.
        if analysis.propWashLabel != "Low", let current = intValue(metadata.filters.dTermLowpassHz), current > 120 {
            filters.append(TuningSuggestion(
                name: "D-term lowpass 1",
                from: "\(current) Hz",
                to: "120 Hz",
                reason: "Low frequency peaks in the 25–90 Hz band look like prop wash; a lower D corner keeps it out of the motors.",
                confidence: "medium",
                commands: ["set dterm_lpf1_static_hz = 120"]
            ))
        }

        // 4. Gains per axis, only from reliable step responses.
        for axis in analysis.axes {
            guard let step = axis.step, step.isReliable else { continue }
            let name = axis.axis.name.lowercased()
            let pid = axis.axis == .roll ? metadata.rollPid : (axis.axis == .pitch ? metadata.pitchPid : metadata.yawPid)
            let overshoot = step.overshootPercent ?? 0
            let rise = step.riseTimeMs ?? 0

            if overshoot > 25, pid.p > 0 {
                let newP = scaled(pid.p, -0.06)
                gains.append(TuningSuggestion(
                    name: "\(axis.axis.name) P",
                    from: "\(pid.p)", to: "\(newP)",
                    reason: String(format: "%@ overshoots by %.0f%%. Trimming P by 6%% lowers the peak.", axis.axis.name, overshoot),
                    confidence: "high",
                    commands: ["set p_\(name) = \(newP)"]
                ))
                if pid.d > 0, axis.axis != .yaw {
                    let newD = scaled(pid.d, 0.08)
                    gains.append(TuningSuggestion(
                        name: "\(axis.axis.name) D",
                        from: "\(pid.d)", to: "\(newD)",
                        reason: "A little more D damps the overshoot without slowing the initial rise.",
                        confidence: "medium",
                        commands: ["set d_\(name) = \(newD)"]
                    ))
                }
            } else if overshoot < 5, rise > 45, worstNoise < 8, pid.p > 0 {
                let newP = scaled(pid.p, 0.05)
                gains.append(TuningSuggestion(
                    name: "\(axis.axis.name) P",
                    from: "\(pid.p)", to: "\(newP)",
                    reason: String(format: "%@ needs %.0f ms to reach the stick rate and noise is low, so there is room for a slightly sharper tune.", axis.axis.name, rise),
                    confidence: "medium",
                    commands: ["set p_\(name) = \(newP)"]
                ))
            }
        }

        if !gains.isEmpty {
            notes.append("Gain changes come only from axes with a reliable step response.")
        } else if analysis.axes.contains(where: { $0.step != nil }) {
            notes.append("The step response was low confidence, so no PID gains are suggested from this log.")
        }

        var suggestions = filters + gains
        if suggestions.isEmpty {
            suggestions.append(TuningSuggestion(
                name: "No change needed",
                from: "current tune", to: "keep it",
                reason: "Nothing in the spectrum or step response justifies a change. Fly the same test again and compare.",
                confidence: "high"
            ))
            notes.append("No change is recommended from this log alone.")
        }
        suggestions = Array(suggestions.prefix(6))

        let summary = notes.isEmpty
            ? "Filters follow the measured spectrum; gains follow the step response."
            : notes.joined(separator: " ")
        return TunerOutput(summary: summary, suggestions: suggestions)
    }
}
