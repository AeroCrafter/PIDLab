import Foundation

struct TuningSuggestion: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var name: String
    var from: String
    var to: String
    var reason: String
    var confidence: String?

    enum CodingKeys: String, CodingKey {
        case name, from, to, reason, confidence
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
                confidence: suggestion.confidence
            )
        }

        return TunerOutput(
            summary: decoded.summary ?? "The model returned \(suggestions.count) changes.",
            suggestions: suggestions
        )
    }
}

/// Deterministic fallback so the tuner is useful without an API key.
enum LocalTuner {
    static func suggest(context: TuningContext) -> TunerOutput {
        let metadata = context.metadata
        let analysis = context.analysis
        var suggestions: [TuningSuggestion] = []
        var notes: [String] = []

        let roll = metadata.rollPid
        let pitch = metadata.pitchPid
        let yaw = metadata.yawPid

        func pct(_ value: Int, _ delta: Double) -> String {
            String(Int((Double(value) * (1 + delta)).rounded()))
        }

        let overshoot = analysis.averageOvershoot ?? 0
        let rise = analysis.averageRiseTime ?? 0
        let worstNoise = analysis.axes.map(\.spectrum.highFrequencyRMS).max() ?? 0

        if overshoot > 25 {
            suggestions.append(TuningSuggestion(
                name: "Roll P", from: "\(roll.p)", to: pct(roll.p, -0.06),
                reason: "Average step overshoot is \(Int(overshoot))%. A 6% reduction trims the peak.",
                confidence: "high"
            ))
            suggestions.append(TuningSuggestion(
                name: "Roll D", from: "\(roll.d)", to: pct(roll.d, 0.08),
                reason: "More D damps the overshoot without slowing the initial rise.",
                confidence: "medium"
            ))
            notes.append("Overshoot dominates the response, so the suggestions focus on damping.")
        } else if overshoot < 5, rise > 45, worstNoise < 8 {
            suggestions.append(TuningSuggestion(
                name: "Roll P", from: "\(roll.p)", to: pct(roll.p, 0.05),
                reason: "The response is soft (rise \(Int(rise)) ms) while gyro noise is low.",
                confidence: "medium"
            ))
            notes.append("Noise headroom allows a slightly sharper tune.")
        }

        if let peak = analysis.axes.flatMap(\.spectrum.peaks).max(by: { $0.prominenceDB < $1.prominenceDB }),
           peak.frequency > 90, peak.frequency < 260, peak.prominenceDB > 8 {
            let suggestedMin = Int((peak.frequency * 0.7 / 10).rounded() * 10)
            let suggestedMax = Int((peak.frequency * 1.4 / 10).rounded() * 10)
            suggestions.append(TuningSuggestion(
                name: "Dynamic notch range", from: "\(metadata.filters.dynamicNotchMinHz)–\(metadata.filters.dynamicNotchMaxHz)",
                to: "\(suggestedMin)–\(suggestedMax)",
                reason: String(format: "A %.0f Hz peak stands %.0f dB above the local floor.", peak.frequency, peak.prominenceDB),
                confidence: "medium"
            ))
            notes.append("A narrow dynamic notch range tracks the measured resonance instead of filtering everything.")
        }

        if worstNoise > 10 {
            suggestions.append(TuningSuggestion(
                name: "Gyro lowpass", from: metadata.filters.gyroLowpassHz, to: "150",
                reason: String(format: "Broadband noise is %.1f °/s RMS. A slightly lower cutoff protects the motors.", worstNoise),
                confidence: "low"
            ))
            notes.append("Fix mechanical noise (props, motors, soft mounting) before filtering harder.")
        }

        if analysis.propWashLabel == "High" || analysis.propWashLabel == "Medium" {
            suggestions.append(TuningSuggestion(
                name: "D-term lowpass", from: metadata.filters.dTermLowpassHz, to: "120",
                reason: "Low frequency peaks in the 25–90 Hz band look like prop wash.",
                confidence: "low"
            ))
        }

        if suggestions.isEmpty {
            suggestions.append(TuningSuggestion(
                name: "Roll P", from: "\(roll.p)", to: "\(roll.p)",
                reason: "The measured response is already healthy. Keep the current tune and compare a fresh log.",
                confidence: "high"
            ))
            notes.append("No change is recommended from this log alone.")
        }

        _ = pitch
        _ = yaw

        let summary = notes.isEmpty
            ? "Local rules analysed the spectrum and step response."
            : notes.joined(separator: " ")

        return TunerOutput(summary: summary, suggestions: suggestions)
    }
}
