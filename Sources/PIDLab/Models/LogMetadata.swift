import Foundation

struct PidTriplet: Codable, Hashable, Sendable {
    var p: Int = 0
    var i: Int = 0
    var d: Int = 0

    var isEmpty: Bool { p == 0 && i == 0 && d == 0 }
    var display: String { "P \(p) · I \(i) · D \(d)" }
}

struct FilterInfo: Codable, Hashable, Sendable {
    var gyroLowpassHz: String = "—"
    var gyroLowpass2Hz: String = "—"
    var dTermLowpassHz: String = "—"
    var dTermLowpass2Hz: String = "—"
    var dynamicNotchQ: String = "—"
    var dynamicNotchMinHz: String = "—"
    var dynamicNotchMaxHz: String = "—"
}

struct LogMetadata: Codable, Hashable, Sendable {
    var craftName: String = "Unknown craft"
    var firmware: String = "Betaflight"
    var firmwareVersion: String = "—"
    var boardInfo: String = "—"
    var logDate: String?
    var sampleRateHz: Double = 0
    var duration: Double = 0
    var frameCount: Int = 0
    var corruptFrames: Int = 0
    var gyroField: String = "gyroADC"
    var hasSetpoint: Bool = false
    var hasMotors: Bool = false
    var hasERPM: Bool = false
    var rollPid = PidTriplet()
    var pitchPid = PidTriplet()
    var yawPid = PidTriplet()
    var filters = FilterInfo()
    var headers: [String: String] = [:]

    var formattedDuration: String {
        let total = Int(duration.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    var frameRateLabel: String {
        guard sampleRateHz > 0 else { return "—" }
        return String(format: "%.0f Hz", sampleRateHz)
    }

    static func make(header: BlackboxHeader, log: FlightLogData, fileName: String) -> LogMetadata {
        var meta = LogMetadata()
        meta.headers = header.properties
        meta.craftName = header["Craft name"]?.isEmpty == false ? header["Craft name"]! : "Unknown craft"
        (meta.firmware, meta.firmwareVersion) = firmware(from: header)
        meta.boardInfo = header["Board information"] ?? header["Board"] ?? "—"
        meta.logDate = header["Log start datetime"]
        meta.sampleRateHz = log.sampleRate
        meta.duration = log.duration
        meta.frameCount = log.sampleCount
        meta.corruptFrames = log.corruptFrames
        meta.gyroField = log.gyroFieldName
        meta.hasSetpoint = log.hasSetpoint
        meta.hasMotors = log.hasMotors
        meta.hasERPM = log.hasERPM

        meta.rollPid = triplet(header["rollPID"])
        meta.pitchPid = triplet(header["pitchPID"])
        meta.yawPid = triplet(header["yawPID"])

        meta.filters.gyroLowpassHz = header["gyro_lpf1_static_hz"] ?? header["gyro_lowpass_hz"] ?? "—"
        meta.filters.gyroLowpass2Hz = header["gyro_lpf2_static_hz"] ?? header["gyro_lowpass2_hz"] ?? "—"
        meta.filters.dTermLowpassHz = header["dterm_lpf1_static_hz"] ?? header["dterm_lowpass_hz"] ?? "—"
        meta.filters.dTermLowpass2Hz = header["dterm_lpf2_static_hz"] ?? header["dterm_lowpass2_hz"] ?? "—"
        meta.filters.dynamicNotchQ = header["dyn_notch_q"] ?? "—"
        meta.filters.dynamicNotchMinHz = header["dyn_notch_min_hz"] ?? "—"
        meta.filters.dynamicNotchMaxHz = header["dyn_notch_max_hz"] ?? "—"

        _ = fileName
        return meta
    }

    /// Betaflight 4.x keeps the legacy `Firmware type:Cleanflight` line for
    /// compatibility and puts the real name and version in `Firmware revision`
    /// (e.g. "Betaflight 4.5.1 (77d01ba3b) STM32F7X2"), so the revision wins.
    private static func firmware(from header: BlackboxHeader) -> (name: String, version: String) {
        let fallback = header["Firmware type"].flatMap { $0.isEmpty ? nil : $0 } ?? "Betaflight"
        let known = ["Betaflight", "Cleanflight", "INAV", "EmuFlight", "Quicksilver"]

        guard let revision = ["Firmware revision", "Firmware version", "Firmware release"]
            .compactMap({ header[$0] })
            .first(where: { !$0.isEmpty }) else {
            return (fallback, "—")
        }

        let tokens = revision.split(separator: " ").map(String.init)
        let name = tokens.first?.split(separator: "/").first.map(String.init) ?? ""

        if known.contains(name) {
            return (name, tokens.count > 1 ? tokens[1] : "—")
        }
        if name.first?.isNumber == true {
            return (fallback, name)
        }
        return (fallback, revision)
    }

    private static func triplet(_ value: String?) -> PidTriplet {
        guard let value else { return PidTriplet() }
        let parts = value.split(separator: ",").compactMap { Int($0) }
        return PidTriplet(
            p: parts.count > 0 ? parts[0] : 0,
            i: parts.count > 1 ? parts[1] : 0,
            d: parts.count > 2 ? parts[2] : 0
        )
    }
}
