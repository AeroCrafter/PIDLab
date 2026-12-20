import Foundation

/// Parser for Betaflight / Cleanflight blackbox binary logs (`.bbl`, `.bfl`).
///
/// The format is a line based header followed by delta encoded binary frames.
/// Frame types mirror the reference implementation: `I` (intra), `P` (inter),
/// `S` (slow), `G` (GPS), `H` (GPS home) and `E` (event).
enum BlackboxParser {

    static let startMarker = "H Product:Blackbox flight data recorder"

    // MARK: - Public entry points

    static func parse(url: URL) throws -> (header: BlackboxHeader, log: FlightLogData) {
        let data = try Data(contentsOf: url)
        return try parse(data: data)
    }

    static func parse(data: Data) throws -> (header: BlackboxHeader, log: FlightLogData) {
        let bytes = [UInt8](data)
        guard bytes.count > startMarker.utf8.count else { throw BlackboxError.notABlackboxFile }

        let prefix = String(decoding: bytes[0..<startMarker.utf8.count], as: UTF8.self)
        guard prefix.hasPrefix(startMarker) else { throw BlackboxError.notABlackboxFile }

        let sessions = sessionRanges(in: bytes)
        var best: (header: BlackboxHeader, log: FlightLogData)?

        for range in sessions {
            guard let parsed = try? parseSession(bytes, range: range) else { continue }
            if best == nil || parsed.log.sampleCount > best!.log.sampleCount {
                best = parsed
            }
        }

        guard let result = best else { throw BlackboxError.headerCorrupt }
        guard result.log.sampleCount > 1 else { throw BlackboxError.noFrames }
        return result
    }

    /// A `.bbl` file can hold several sessions back to back. Each one starts
    /// with the product header line.
    private static func sessionRanges(in bytes: [UInt8]) -> [Range<Int>] {
        let marker = Array(startMarker.utf8)
        var starts: [Int] = []
        var index = 0

        while index + marker.count <= bytes.count {
            if bytes[index] == marker[0], Array(bytes[index..<(index + marker.count)]) == marker {
                starts.append(index)
                index += marker.count
            } else {
                index += 1
            }
        }

        guard !starts.isEmpty else { return [0..<bytes.count] }
        return starts.enumerated().map { offset, start in
            let end = offset + 1 < starts.count ? starts[offset + 1] : bytes.count
            return start..<end
        }
    }

    private static func parseSession(
        _ bytes: [UInt8],
        range: Range<Int>
    ) throws -> (header: BlackboxHeader, log: FlightLogData) {
        var (header, headerEnd) = try parseHeader(bytes, startingAt: range.lowerBound, limit: range.upperBound)
        try buildFrameDefinitions(&header)
        let log = try parseFrames(bytes, headerStart: headerEnd, end: range.upperBound, header: header)
        return (header, log)
    }

    // MARK: - Header

    private static func parseHeader(
        _ bytes: [UInt8],
        startingAt start: Int,
        limit: Int
    ) throws -> (BlackboxHeader, Int) {
        var header = BlackboxHeader()
        var pos = start

        while pos + 1 < limit, bytes[pos] == 0x48, bytes[pos + 1] == 0x20 { // "H "
            var lineEnd = pos + 2
            while lineEnd < limit, bytes[lineEnd] != 0x0A { lineEnd += 1 }
            guard lineEnd < limit else { break }

            var lineBytes = Array(bytes[(pos + 2)..<lineEnd])
            if lineBytes.last == 0x0D { lineBytes.removeLast() }
            let line = String(decoding: lineBytes, as: UTF8.self)
            pos = lineEnd + 1

            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[line.startIndex..<colon])
            let value = String(line[line.index(after: colon)...])

            if key.hasPrefix("Field ") {
                applyFieldHeader(key: key, value: value, header: &header)
            } else {
                header.properties[key] = value
            }
        }

        guard header.properties["Data version"] != nil || !header.fieldNames.isEmpty else {
            throw BlackboxError.headerCorrupt
        }
        return (header, pos)
    }

    private static func applyFieldHeader(key: String, value: String, header: inout BlackboxHeader) {
        // "Field I name" -> frame "I", info "name"
        let parts = key.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
        guard parts.count == 3, parts[1].count == 1, let frame = parts[1].first else { return }
        let info = String(parts[2])
        let values = value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }

        switch info {
        case "name":
            header.fieldNames[frame] = values.map(translateLegacyName)
        case "signed":
            header.fieldSigned[frame] = values.map { Int($0) == 1 }
        case "predictor":
            header.fieldPredictor[frame] = values.compactMap { Int($0) }
        case "encoding":
            header.fieldEncoding[frame] = values.compactMap { Int($0) }
        default:
            break
        }
    }

    private static func translateLegacyName(_ name: String) -> String {
        switch name {
        case "gyro[0]": return "gyroADC[0]"
        case "gyro[1]": return "gyroADC[1]"
        case "gyro[2]": return "gyroADC[2]"
        case "accel[0]": return "accSmooth[0]"
        case "accel[1]": return "accSmooth[1]"
        case "accel[2]": return "accSmooth[2]"
        default: return name
        }
    }

    private static func buildFrameDefinitions(_ header: inout BlackboxHeader) throws {
        let frames: [Character] = ["I", "P", "S", "G", "H"]

        for frame in frames {
            guard let names = header.fieldNames[frame], !names.isEmpty else { continue }
            var predictors = header.fieldPredictor[frame] ?? []
            var encodings = header.fieldEncoding[frame] ?? []

            if predictors.count < names.count {
                predictors.append(contentsOf: Array(repeating: 0, count: names.count - predictors.count))
            }
            if encodings.count < names.count {
                encodings.append(contentsOf: Array(repeating: 0, count: names.count - encodings.count))
            }

            let signed = header.fieldSigned[frame] ?? Array(repeating: false, count: names.count)
            let index = Dictionary(names.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })

            header.frameDefinitions[frame] = FrameDefinition(
                names: names,
                signed: signed,
                predictor: Array(predictors.prefix(names.count)),
                encoding: Array(encodings.prefix(names.count)),
                index: index
            )
        }

        guard let iDef = header.frameDefinitions["I"] else {
            throw BlackboxError.missingFrameDefinition("I")
        }
        guard let pPredictors = header.fieldPredictor["P"],
              let pEncodings = header.fieldEncoding["P"],
              pPredictors.count >= iDef.count,
              pEncodings.count >= iDef.count else {
            throw BlackboxError.missingFrameDefinition("P")
        }

        // A P frame always carries exactly the same fields as an I frame.
        header.frameDefinitions["P"] = FrameDefinition(
            names: iDef.names,
            signed: iDef.signed,
            predictor: Array(pPredictors.prefix(iDef.count)),
            encoding: Array(pEncodings.prefix(iDef.count)),
            index: iDef.index
        )
    }

    // MARK: - Frame stream

    private enum Marker: UInt8 {
        case i = 0x49, p = 0x50, s = 0x53, g = 0x47, h = 0x48, e = 0x45

        var isMain: Bool { self == .i || self == .p }
    }

    private struct ParseState {
        var current: [Int32]
        var previous: [Int32]
        var previous2: [Int32]
        var lastSlow: [Int32]
        var lastGPS: [Int32]
        var lastHome: [Int32]
        var lastMainIteration: Int32 = -1
        var lastMainTime: Int32 = -1
    }

    private static func parseFrames(
        _ bytes: [UInt8],
        headerStart: Int,
        end: Int,
        header: BlackboxHeader
    ) throws -> FlightLogData {
        var log = FlightLogData()

        let iDef = header.frameDefinitions["I"]!
        let pDef = header.frameDefinitions["P"]!
        let sDef = header.frameDefinitions["S"]
        let gDef = header.frameDefinitions["G"]
        let hDef = header.frameDefinitions["H"]

        guard iDef.count > 1 else { throw BlackboxError.headerCorrupt }
        let idxIteration = iDef.index["loopIteration"] ?? 0
        let idxTime = iDef.index["time"] ?? 1

        let gyroField = preferredGyroField(iDef)
        log.gyroFieldName = gyroField

        let gyroIndices = [0, 1, 2].map { iDef.index["\(gyroField)[\($0)]"] }
        let setpointIndices = [0, 1, 2].map { iDef.index["setpoint[\($0)]"] }
        let motorIndices = [0, 1, 2, 3].map { iDef.index["motor[\($0)]"] }
        let erpmIndices = [0, 1, 2, 3].map { iDef.index["eRPM[\($0)]"] ?? iDef.index["rpm[\($0)]"] }
        let throttleIndex = iDef.index["rcCommand[3]"] ?? iDef.index["throttle"]

        let highResScale = Double(header.int("blackbox_high_resolution").map { $0 > 0 ? 10.0 : 1.0 } ?? 1.0)
        let gyroScale = parseGyroScale(
            header["gyroScale"] ?? header["gyro_scale"] ?? header["gyro.scale"]
        ) ?? 1.0

        var state = ParseState(
            current: [Int32](repeating: 0, count: iDef.count),
            previous: [Int32](repeating: 0, count: iDef.count),
            previous2: [Int32](repeating: 0, count: iDef.count),
            lastSlow: [Int32](repeating: 0, count: sDef?.count ?? 0),
            lastGPS: [Int32](repeating: 0, count: gDef?.count ?? 0),
            lastHome: [Int32](repeating: 0, count: hDef?.count ?? 0)
        )

        let minThrottle = Int32(header.int("minthrottle") ?? 1000)
        let motorOutputZero = Int32(
            header["motorOutput"]?.split(separator: ",").first.flatMap { Int($0) } ?? 1000
        )
        let vbatref = Int32(header.int("vbatref") ?? 0)
        let frameIntervalI = Int32(header.int("I interval") ?? 32)
        let (pNum, pDenom) = parsePInterval(header)
        let motor0Index = iDef.index["motor[0]"]

        var pos = headerStart
        var ended = false

        while pos < end, !ended {
            let frameStart = pos
            guard let marker = Marker(rawValue: bytes[pos]) else {
                pos += 1
                continue
            }

            let def: FrameDefinition?
            switch marker {
            case .i: def = iDef
            case .p: def = pDef
            case .s: def = sDef
            case .g: def = gDef
            case .h: def = hDef
            case .e: def = nil
            }

            if def == nil && marker != .e {
                pos += 1
                continue
            }

            var reader = ByteReader(bytes: bytes, start: pos + 1, end: end)
            var endOfLog = false

            do {
                if marker == .e {
                    endOfLog = try parseEvent(reader: &reader)
                } else {
                    let def = def!
                    let skipped = marker.isMain
                        ? countSkippedFrames(state: state, frameIntervalI: frameIntervalI, pNum: pNum, pDenom: pDenom)
                        : 0

                    switch marker {
                    case .i, .p:
                        try decodeFrame(
                            reader: &reader,
                            def: def,
                            target: &state.current,
                            previous: state.previous,
                            previous2: state.previous2,
                            skipped: skipped,
                            minThrottle: minThrottle,
                            motorOutputZero: motorOutputZero,
                            vbatref: vbatref,
                            motor0Index: motor0Index,
                            home: state.lastHome,
                            lastMainTime: state.lastMainTime
                        )
                    case .s:
                        try decodeFrame(
                            reader: &reader,
                            def: def,
                            target: &state.lastSlow,
                            previous: nil,
                            previous2: nil,
                            skipped: 0,
                            minThrottle: minThrottle,
                            motorOutputZero: motorOutputZero,
                            vbatref: vbatref,
                            motor0Index: motor0Index,
                            home: state.lastHome,
                            lastMainTime: state.lastMainTime
                        )
                    case .g:
                        try decodeFrame(
                            reader: &reader,
                            def: def,
                            target: &state.lastGPS,
                            previous: nil,
                            previous2: nil,
                            skipped: 0,
                            minThrottle: minThrottle,
                            motorOutputZero: motorOutputZero,
                            vbatref: vbatref,
                            motor0Index: motor0Index,
                            home: state.lastHome,
                            lastMainTime: state.lastMainTime
                        )
                    case .h:
                        try decodeFrame(
                            reader: &reader,
                            def: def,
                            target: &state.lastHome,
                            previous: nil,
                            previous2: nil,
                            skipped: 0,
                            minThrottle: minThrottle,
                            motorOutputZero: motorOutputZero,
                            vbatref: vbatref,
                            motor0Index: motor0Index,
                            home: state.lastHome,
                            lastMainTime: state.lastMainTime
                        )
                    case .e:
                        break
                    }
                }
            } catch {
                pos = frameStart + 1
                continue
            }

            let frameEnd = reader.pos
            let frameSize = frameEnd - frameStart
            let nextIsBoundary = frameEnd >= end || Marker(rawValue: bytes[frameEnd]) != nil

            guard frameSize <= 256, nextIsBoundary else {
                log.corruptFrames += 1
                pos = frameStart + 1
                continue
            }

            if marker == .e {
                if endOfLog { ended = true }
                pos = frameEnd
                continue
            }

            if marker.isMain {
                let iteration = state.current[idxIteration]
                let time = state.current[idxTime]
                let accepted: Bool

                if state.lastMainIteration == -1 {
                    accepted = true
                } else {
                    accepted = iteration >= state.lastMainIteration
                        && iteration < state.lastMainIteration + 5000
                        && time >= state.lastMainTime
                        && time < state.lastMainTime + 10_000_000
                }

                if accepted {
                    state.lastMainIteration = iteration
                    state.lastMainTime = time
                    appendFrame(
                        to: &log,
                        current: state.current,
                        time: time,
                        gyroIndices: gyroIndices,
                        setpointIndices: setpointIndices,
                        motorIndices: motorIndices,
                        erpmIndices: erpmIndices,
                        throttleIndex: throttleIndex
                    )
                } else {
                    log.corruptFrames += 1
                }

                if marker == .i {
                    // After an I frame we cannot look further back, so both
                    // history slots point at the intra frame.
                    state.previous = state.current
                    state.previous2 = state.current
                } else {
                    state.previous2 = state.previous
                    state.previous = state.current
                }
            }

            pos = frameEnd
        }

        // Convert raw gyro units into degrees / second.
        let gyroFactor = gyroScale / highResScale
        for axis in 0..<3 {
            log.axes[axis].gyro = log.axes[axis].gyro.map { $0 * gyroFactor }
            log.axes[axis].setpoint = log.axes[axis].setpoint.map { $0 / highResScale }
        }
        log.throttle = log.throttle.map { $0 / highResScale }

        if let first = log.time.first, let last = log.time.last {
            log.duration = last - first
        }
        if log.duration > 0 {
            // The elapsed time from the first to last sample spans N - 1 intervals.
            log.sampleRate = Double(log.sampleCount - 1) / log.duration
        }
        return log
    }

    private static func appendFrame(
        to log: inout FlightLogData,
        current: [Int32],
        time: Int32,
        gyroIndices: [Int?],
        setpointIndices: [Int?],
        motorIndices: [Int?],
        erpmIndices: [Int?],
        throttleIndex: Int?
    ) {
        log.time.append(Double(time) / 1_000_000.0)

        for axis in 0..<3 {
            log.axes[axis].gyro.append(gyroIndices[axis].map { Double(current[$0]) } ?? 0)
            if setpointIndices.allSatisfy({ $0 != nil }) {
                log.axes[axis].setpoint.append(Double(current[setpointIndices[axis]!]))
            }
        }
        if motorIndices.allSatisfy({ $0 != nil }) {
            for motor in 0..<4 {
                log.motors[motor].append(Double(current[motorIndices[motor]!]))
            }
        }
        if let throttleIndex {
            log.throttle.append(Double(current[throttleIndex]))
        }
        if erpmIndices.allSatisfy({ $0 != nil }) {
            for motor in 0..<4 {
                log.erpm[motor].append(Double(current[erpmIndices[motor]!]))
            }
        }
    }

    private static func preferredGyroField(_ def: FrameDefinition) -> String {
        if def.index["gyroUnfilt[0]"] != nil { return "gyroUnfilt" }
        if def.index["gyroADC[0]"] != nil { return "gyroADC" }
        if def.index["gyro[0]"] != nil { return "gyro" }
        return "gyroADC"
    }

    private static func parsePInterval(_ header: BlackboxHeader) -> (Int32, Int32) {
        if let interval = header["P interval"] {
            let parts = interval.split(separator: "/")
            if parts.count == 2, let num = Int32(parts[0]), let denom = Int32(parts[1]), denom > 0 {
                return (num, denom)
            }
            if let denom = Int32(interval), denom > 0 {
                return (1, denom)
            }
        }
        return (1, 1)
    }

    private static func countSkippedFrames(
        state: ParseState,
        frameIntervalI: Int32,
        pNum: Int32,
        pDenom: Int32
    ) -> Int32 {
        guard state.lastMainIteration >= 0 else { return 0 }
        let intervalI = max(frameIntervalI, 1)
        let denom = max(pDenom, 1)
        let num = max(pNum, 1)

        func shouldHaveFrame(_ frameIndex: Int32) -> Bool {
            ((frameIndex % intervalI) + num - 1) % denom < num
        }

        var count: Int32 = 0
        var index = state.lastMainIteration + 1
        while !shouldHaveFrame(index), count < 5000 {
            count += 1
            index += 1
        }
        return count
    }

    // MARK: - Frame decoding

    private static func decodeFrame(
        reader: inout ByteReader,
        def: FrameDefinition,
        target: inout [Int32],
        previous: [Int32]?,
        previous2: [Int32]?,
        skipped: Int32,
        minThrottle: Int32,
        motorOutputZero: Int32,
        vbatref: Int32,
        motor0Index: Int?,
        home: [Int32],
        lastMainTime: Int32
    ) throws {
        var values = [Int32](repeating: 0, count: 8)
        var i = 0

        while i < def.count {
            let predictor = def.predictor[i]

            if predictor == 6 { // always increments
                let base = previous?[safe: i] ?? 0
                target[i] = base + skipped + 1
                i += 1
                continue
            }

            func store(_ raw: Int32) {
                target[i] = apply(
                    predictor: predictor,
                    value: raw,
                    index: i,
                    current: target,
                    previous: previous,
                    previous2: previous2,
                    minThrottle: minThrottle,
                    motorOutputZero: motorOutputZero,
                    vbatref: vbatref,
                    motor0Index: motor0Index,
                    home: home,
                    lastMainTime: lastMainTime
                )
            }

            switch def.encoding[i] {
            case 0:
                store(try reader.readSignedVB())
                i += 1

            case 1:
                store(Int32(bitPattern: try reader.readUnsignedVB()))
                i += 1

            case 3:
                let raw = try reader.readUnsignedVB()
                store(-SignExtend.value(Int(raw), 14))
                i += 1

            case 6: // TAG8_8SVB
                var groupEnd = i + 1
                while groupEnd < i + 8, groupEnd < def.count, def.encoding[groupEnd] == 6 {
                    groupEnd += 1
                }
                let groupCount = groupEnd - i
                try readTag8_8SVB(reader: &reader, values: &values, count: groupCount)
                for j in 0..<groupCount {
                    target[i] = apply(
                        predictor: def.predictor[i], value: values[j], index: i,
                        current: target, previous: previous, previous2: previous2,
                        minThrottle: minThrottle, motorOutputZero: motorOutputZero,
                        vbatref: vbatref, motor0Index: motor0Index, home: home,
                        lastMainTime: lastMainTime
                    )
                    i += 1
                }

            case 7: // TAG2_3S32
                try readTag2_3S32(reader: &reader, values: &values)
                for j in 0..<3 where i < def.count {
                    target[i] = apply(
                        predictor: def.predictor[i], value: values[j], index: i,
                        current: target, previous: previous, previous2: previous2,
                        minThrottle: minThrottle, motorOutputZero: motorOutputZero,
                        vbatref: vbatref, motor0Index: motor0Index, home: home,
                        lastMainTime: lastMainTime
                    )
                    i += 1
                }

            case 8: // TAG8_4S16
                let block = try reader.readTag8_4S16V2
                for j in 0..<4 where i < def.count {
                    target[i] = apply(
                        predictor: def.predictor[i], value: block[j], index: i,
                        current: target, previous: previous, previous2: previous2,
                        minThrottle: minThrottle, motorOutputZero: motorOutputZero,
                        vbatref: vbatref, motor0Index: motor0Index, home: home,
                        lastMainTime: lastMainTime
                    )
                    i += 1
                }

            case 9: // NULL
                store(0)
                i += 1

            case 10: // TAG2_3SVARIABLE
                try readTag2_3SVariable(reader: &reader, values: &values)
                for j in 0..<3 where i < def.count {
                    target[i] = apply(
                        predictor: def.predictor[i], value: values[j], index: i,
                        current: target, previous: previous, previous2: previous2,
                        minThrottle: minThrottle, motorOutputZero: motorOutputZero,
                        vbatref: vbatref, motor0Index: motor0Index, home: home,
                        lastMainTime: lastMainTime
                    )
                    i += 1
                }

            default:
                throw BlackboxError.headerCorrupt
            }
        }
    }

    private static func apply(
        predictor: Int,
        value: Int32,
        index: Int,
        current: [Int32],
        previous: [Int32]?,
        previous2: [Int32]?,
        minThrottle: Int32,
        motorOutputZero: Int32,
        vbatref: Int32,
        motor0Index: Int?,
        home: [Int32],
        lastMainTime: Int32
    ) -> Int32 {
        var value = value
        switch predictor {
        case 1:
            if let previous, index < previous.count { value &+= previous[index] }
        case 2:
            if let previous, let previous2, index < previous.count, index < previous2.count {
                value &+= 2 &* previous[index] &- previous2[index]
            }
        case 3:
            if let previous, let previous2, index < previous.count, index < previous2.count {
                value &+= (previous[index] &+ previous2[index]) / 2
            }
        case 4:
            value &+= minThrottle
        case 5:
            if let motor0Index, motor0Index < current.count {
                value &+= current[motor0Index]
            }
        case 7:
            if index < home.count { value &+= home[index] }
        case 8:
            value &+= 1500
        case 9:
            value &+= vbatref
        case 10:
            value &+= lastMainTime
        case 11:
            value &+= motorOutputZero
        default:
            break
        }
        return value
    }

    // MARK: - Tag encodings

    private static func readTag8_8SVB(reader: inout ByteReader, values: inout [Int32], count: Int) throws {
        if count == 1 {
            values[0] = try reader.readSignedVB()
            return
        }
        var header = try reader.readByte()
        for i in 0..<8 {
            if header & 0x01 != 0 {
                values[i] = try reader.readSignedVB()
            } else {
                values[i] = 0
            }
            header >>= 1
        }
    }

    private static func readTag2_3S32(reader: inout ByteReader, values: inout [Int32]) throws {
        var lead = try reader.readByte()
        switch lead >> 6 {
        case 0:
            values[0] = SignExtend.value(Int((lead >> 4) & 0x03), 2)
            values[1] = SignExtend.value(Int((lead >> 2) & 0x03), 2)
            values[2] = SignExtend.value(Int(lead & 0x03), 2)
        case 1:
            values[0] = SignExtend.value(Int(lead & 0x0F), 4)
            lead = try reader.readByte()
            values[1] = SignExtend.value(Int(lead >> 4), 4)
            values[2] = SignExtend.value(Int(lead & 0x0F), 4)
        case 2:
            values[0] = SignExtend.value(Int(lead & 0x3F), 6)
            lead = try reader.readByte()
            values[1] = SignExtend.value(Int(lead & 0x3F), 6)
            lead = try reader.readByte()
            values[2] = SignExtend.value(Int(lead & 0x3F), 6)
        default:
            for i in 0..<3 {
                switch lead & 0x03 {
                case 0:
                    values[i] = SignExtend.value(Int(try reader.readByte()), 8)
                case 1:
                    values[i] = SignExtend.value(Int(try reader.readU16()), 16)
                case 2:
                    let lo = UInt32(try reader.readByte())
                    let mid = UInt32(try reader.readByte())
                    let hi = UInt32(try reader.readByte())
                    values[i] = SignExtend.value(Int(lo | (mid << 8) | (hi << 16)), 24)
                default:
                    values[i] = Int32(bitPattern: try reader.readU32())
                }
                lead >>= 2
            }
        }
    }

    private static func readTag2_3SVariable(reader: inout ByteReader, values: inout [Int32]) throws {
        let lead = try reader.readByte()
        switch lead >> 6 {
        case 0:
            values[0] = SignExtend.value(Int((lead >> 4) & 0x03), 2)
            values[1] = SignExtend.value(Int((lead >> 2) & 0x03), 2)
            values[2] = SignExtend.value(Int(lead & 0x03), 2)
        case 1:
            values[0] = SignExtend.value(Int((lead & 0x3E) >> 1), 5)
            let second = try reader.readByte()
            values[1] = SignExtend.value(Int(((lead & 0x01) << 4) | (second >> 4)), 5)
            values[2] = SignExtend.value(Int(second & 0x0F), 4)
        case 2:
            let second = try reader.readByte()
            values[0] = SignExtend.value(Int(((lead & 0x3F) << 2) | (second >> 6)), 8)
            let third = try reader.readByte()
            values[1] = SignExtend.value(Int(((second & 0x3F) << 1) | (third >> 7)), 7)
            values[2] = SignExtend.value(Int(third & 0x7F), 7)
        default:
            var selector = lead
            for i in 0..<3 {
                switch selector & 0x03 {
                case 0:
                    values[i] = SignExtend.value(Int(try reader.readByte()), 8)
                case 1:
                    values[i] = SignExtend.value(Int(try reader.readU16()), 16)
                case 2:
                    let lo = UInt32(try reader.readByte())
                    let mid = UInt32(try reader.readByte())
                    let hi = UInt32(try reader.readByte())
                    values[i] = SignExtend.value(Int(lo | (mid << 8) | (hi << 16)), 24)
                default:
                    values[i] = Int32(bitPattern: try reader.readU32())
                }
                selector >>= 2
            }
        }
    }

    // MARK: - Events

    private static func parseEvent(reader: inout ByteReader) throws -> Bool {
        let type = try reader.readByte()
        switch type {
        case 0:
            _ = try reader.readUnsignedVB()
        case 10:
            for _ in 0..<5 { _ = try reader.readByte() }
        case 11, 20:
            for _ in 0..<4 { _ = try reader.readByte() }
        case 12:
            for _ in 0..<3 { _ = try reader.readU16() }
        case 13:
            let tmp = try reader.readByte()
            if tmp < 128 { _ = try reader.readSignedVB() } else { _ = try reader.readU32() }
        case 14, 30:
            _ = try reader.readUnsignedVB()
            _ = try reader.readUnsignedVB()
        case 15:
            _ = try reader.readUnsignedVB()
        case 40:
            _ = try reader.readByte()
            _ = try reader.readU32()
        case 255:
            return reader.readString(11) == "End of log\0"
        default:
            throw BlackboxError.headerCorrupt
        }
        return false
    }

    // MARK: - Header helpers

    private static func parseGyroScale(_ value: String?) -> Double? {
        guard let value, !value.isEmpty else { return nil }
        // Betaflight writes the scale as the raw bits of a float, e.g. 0x3f800000 = 1.0.
        if value.lowercased().hasPrefix("0x"), let bits = UInt32(value.dropFirst(2), radix: 16) {
            let scale = Float(bitPattern: bits)
            if scale.isFinite, scale > 0, scale < 10_000 { return Double(scale) }
        }
        return Double(value)
    }}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private extension ByteReader {
    var readTag8_4S16V2: [Int32] {
        mutating get throws {
            let fieldZero: UInt8 = 0, field4Bit: UInt8 = 1, field8Bit: UInt8 = 2, field16Bit: UInt8 = 3
            var selector = try readByte()
            var values = [Int32](repeating: 0, count: 4)
            var buffer: UInt8 = 0
            var nibbleIndex = 0

            for i in 0..<4 {
                switch selector & 0x03 {
                case fieldZero:
                    values[i] = 0
                case field4Bit:
                    if nibbleIndex == 0 {
                        buffer = try readByte()
                        values[i] = SignExtend.value(Int(buffer >> 4), 4)
                        nibbleIndex = 1
                    } else {
                        values[i] = SignExtend.value(Int(buffer & 0x0F), 4)
                        nibbleIndex = 0
                    }
                case field8Bit:
                    if nibbleIndex == 0 {
                        values[i] = SignExtend.value(Int(try readByte()), 8)
                    } else {
                        var combined = Int(buffer & 0x0F) << 4
                        buffer = try readByte()
                        combined |= Int(buffer >> 4)
                        values[i] = SignExtend.value(combined, 8)
                    }
                case field16Bit:
                    if nibbleIndex == 0 {
                        let hi = try readByte()
                        let lo = try readByte()
                        values[i] = SignExtend.value(Int(hi) << 8 | Int(lo), 16)
                    } else {
                        let b1 = try readByte()
                        let b2 = try readByte()
                        let combined = (Int(buffer & 0x0F) << 12) | (Int(b1) << 4) | Int(b2 >> 4)
                        values[i] = SignExtend.value(combined, 16)
                        buffer = b2
                    }
                default:
                    break
                }
                selector >>= 2
            }
            return values
        }
    }
}
