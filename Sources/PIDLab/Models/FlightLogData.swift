import Foundation

/// A decoded flight log, ready for analysis and plotting.
struct FlightLogData: Sendable {
    struct Axis: Sendable {
        var gyro: [Double] = []
        var setpoint: [Double] = []
    }

    var time: [Double] = []
    /// Gyro per axis in degrees / second.
    var axes: [Axis] = [Axis(), Axis(), Axis()]
    /// Motor outputs per motor, 0...1 when normalised, raw otherwise.
    var motors: [[Double]] = [[], [], [], []]
    var throttle: [Double] = []
    var erpm: [[Double]] = [[], [], [], []]
    var sampleRate: Double = 0
    var duration: Double = 0
    var corruptFrames: Int = 0
    var gyroFieldName: String = "gyroADC"

    var sampleCount: Int { time.count }
    var hasSetpoint: Bool { axes.contains { !$0.setpoint.isEmpty } }
    var hasMotors: Bool { motors.contains { !$0.isEmpty } }
    var hasERPM: Bool { erpm.contains { !$0.isEmpty } }
}

/// Header information extracted from a Betaflight blackbox file.
struct BlackboxHeader: Sendable {
    var properties: [String: String] = [:]
    var intFields: [String] = []
    var fieldNames: [Character: [String]] = [:]
    var fieldSigned: [Character: [Bool]] = [:]
    var fieldPredictor: [Character: [Int]] = [:]
    var fieldEncoding: [Character: [Int]] = [:]

    var frameDefinitions: [Character: FrameDefinition] = [:]

    subscript(_ key: String) -> String? { properties[key] }

    func int(_ key: String) -> Int? { properties[key].flatMap { Int($0) } }
}

struct FrameDefinition: Sendable {
    var names: [String]
    var signed: [Bool]
    var predictor: [Int]
    var encoding: [Int]
    var count: Int { names.count }
    var index: [String: Int]
}

enum BlackboxError: LocalizedError {
    case notABlackboxFile
    case headerCorrupt
    case missingFrameDefinition(String)
    case noFrames

    var errorDescription: String? {
        switch self {
        case .notABlackboxFile:
            return "This file is not a Betaflight blackbox log."
        case .headerCorrupt:
            return "The blackbox header is incomplete or corrupt."
        case .missingFrameDefinition(let frame):
            return "The log is missing required \(frame) frame definitions."
        case .noFrames:
            return "No flight frames were found in this log."
        }
    }
}
