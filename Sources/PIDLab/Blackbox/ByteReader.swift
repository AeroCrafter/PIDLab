import Foundation

/// Minimal binary reader implementing the blackbox variable-byte encodings.
struct ByteReader {
    let bytes: [UInt8]
    var pos: Int
    let end: Int

    init(bytes: [UInt8], start: Int, end: Int) {
        self.bytes = bytes
        self.pos = start
        self.end = min(end, bytes.count)
    }

    var isAtEnd: Bool { pos >= end }

    mutating func readByte() throws -> UInt8 {
        guard pos < end else { throw BlackboxError.headerCorrupt }
        defer { pos += 1 }
        return bytes[pos]
    }

    mutating func readUnsignedVB() throws -> UInt32 {
        var result: UInt32 = 0
        var shift: UInt32 = 0
        for _ in 0..<5 {
            let b = try readByte()
            result |= UInt32(b & 0x7F) << shift
            if b < 0x80 { return result }
            shift += 7
        }
        return result
    }

    /// ZigZag decoded variable byte value.
    mutating func readSignedVB() throws -> Int32 {
        let raw = try readUnsignedVB()
        return Int32(bitPattern: (raw >> 1) ^ (~(raw & 1) &+ 1))
    }

    mutating func readU16() throws -> UInt16 {
        let lo = UInt16(try readByte())
        let hi = UInt16(try readByte())
        return lo | (hi << 8)
    }

    mutating func readS16() throws -> Int16 {
        Int16(bitPattern: try readU16())
    }

    mutating func readU32() throws -> UInt32 {
        let b0 = UInt32(try readByte())
        let b1 = UInt32(try readByte())
        let b2 = UInt32(try readByte())
        let b3 = UInt32(try readByte())
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }

    mutating func readString(_ length: Int) -> String {
        let slice = Array(bytes[pos..<min(pos + length, end)])
        pos = min(pos + length, end)
        return String(decoding: slice, as: UTF8.self)
    }
}

enum SignExtend {
    static func value(_ bits: Int, _ width: Int) -> Int32 {
        let signMask = 1 << (width - 1)
        let mask = (1 << width) - 1
        let v = bits & mask
        return Int32(v & signMask != 0 ? v - (1 << width) : v)
    }
}
