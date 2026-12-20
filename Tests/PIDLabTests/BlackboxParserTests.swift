import Foundation
import Testing
@testable import PIDLab

// Minimal I frames with an unsigned loop counter and a timestamp in microseconds.
private func parseFrames(_ bytes: [UInt8]) throws -> FlightLogData {
    let header = """
    H Product:Blackbox flight data recorder by Nicholas Sherlock
    H Data version:2
    H Field I name:loopIteration,time
    H Field I predictor:0,0
    H Field I encoding:1,1
    H Field P predictor:0,0
    H Field P encoding:1,1

    """
    return try BlackboxParser.parse(data: Data(header.utf8) + Data(bytes)).log
}

@Test func sampleRateCountsIntervalsBetweenSamples() throws {
    // 1000, 2000, 3000 microseconds. Three samples span two 1 ms intervals.
    let log = try parseFrames([0x49, 0, 0xE8, 0x07, 0x49, 1, 0xD0, 0x0F, 0x49, 2, 0xB8, 0x17])
    #expect(log.sampleCount == 3)
    #expect(abs(log.duration - 0.002) < 1e-9)
    #expect(abs(log.sampleRate - 1000) < 1e-6)
}

@Test func twoSamplesDefineOneInterval() throws {
    let log = try parseFrames([0x49, 0, 0, 0x49, 1, 0xD0, 0x0F])
    #expect(log.sampleRate == 500)
}

@Test func coincidentTimestampsHaveNoMeasurableRate() throws {
    let log = try parseFrames([0x49, 0, 1, 0x49, 1, 1])
    #expect(log.sampleRate == 0)
}
