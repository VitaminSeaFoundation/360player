import Foundation

/// Big-endian reader over an in-memory slice. Out-of-range reads return nil rather than trap,
/// because camera files are untrusted input.
struct ByteCursor {
    let data: Data
    private(set) var offset: Int
    let end: Int

    init(_ data: Data, offset: Int = 0, end: Int? = nil) {
        self.data = data
        self.offset = data.startIndex + offset
        self.end = end.map { data.startIndex + $0 } ?? data.endIndex
    }

    var remaining: Int { max(0, end - offset) }

    mutating func skip(_ n: Int) -> Bool {
        guard n >= 0, remaining >= n else { return false }
        offset += n
        return true
    }

    mutating func u8() -> UInt8? {
        guard remaining >= 1 else { return nil }
        defer { offset += 1 }
        return data[offset]
    }

    mutating func u16() -> UInt16? {
        guard remaining >= 2 else { return nil }
        defer { offset += 2 }
        return UInt16(data[offset]) << 8 | UInt16(data[offset + 1])
    }

    mutating func u32() -> UInt32? {
        guard remaining >= 4 else { return nil }
        var v: UInt32 = 0
        for i in 0..<4 { v = v << 8 | UInt32(data[offset + i]) }
        offset += 4
        return v
    }

    mutating func u64() -> UInt64? {
        guard remaining >= 8 else { return nil }
        var v: UInt64 = 0
        for i in 0..<8 { v = v << 8 | UInt64(data[offset + i]) }
        offset += 8
        return v
    }

    mutating func i32() -> Int32? { u32().map { Int32(bitPattern: $0) } }

    mutating func fourCC() -> String? {
        guard remaining >= 4 else { return nil }
        defer { offset += 4 }
        return String(decoding: data[offset..<offset + 4], as: UTF8.self)
    }
}
