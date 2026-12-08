import Foundation

/// Builds tiny synthetic MP4 box trees for parser tests (no sample data).
enum MP4 {
    static func box(_ type: String, _ payload: Data) -> Data {
        var d = Data()
        d.append(u32(UInt32(8 + payload.count)))
        d.append(Data(type.utf8))
        d.append(payload)
        return d
    }

    static func box(_ type: String, _ children: [Data]) -> Data {
        box(type, cat(children))
    }

    static func cat(_ parts: [Data]) -> Data { parts.reduce(into: Data()) { $0.append($1) } }

    static func u8(_ v: UInt8) -> Data { Data([v]) }
    static func u16(_ v: UInt16) -> Data { Data([UInt8(v >> 8), UInt8(v & 0xff)]) }
    static func u32(_ v: UInt32) -> Data { Data((0..<4).map { UInt8((v >> (24 - 8 * $0)) & 0xff) }) }
    static func i32(_ v: Int32) -> Data { u32(UInt32(bitPattern: v)) }
    static func zeros(_ n: Int) -> Data { Data(count: n) }

    static func mvhd(timescale: UInt32, duration: UInt32, creation: UInt32 = 0) -> Data {
        box("mvhd", cat([u8(0), zeros(3), u32(creation), u32(0), u32(timescale), u32(duration), zeros(80)]))
    }

    static func tkhd(trackID: Int32) -> Data {
        box("tkhd", cat([u8(0), zeros(3), u32(0), u32(0), i32(trackID), zeros(64)]))
    }

    static func hdlr(_ handler: String) -> Data {
        box("hdlr", cat([zeros(4), zeros(4), Data(handler.utf8), zeros(12), Data([0])]))
    }

    static func mdhd(timescale: UInt32, duration: UInt32) -> Data {
        box("mdhd", cat([u8(0), zeros(3), u32(0), u32(0), u32(timescale), u32(duration), zeros(4)]))
    }

    static func visualSampleEntry(_ codec: String, width: UInt16, height: UInt16, children: [Data] = []) -> Data {
        let parts: [Data] = [zeros(6), u16(1), zeros(16), u16(width), u16(height),
                             u32(0x0048_0000), u32(0x0048_0000), zeros(4), u16(1), zeros(32), u16(0x18), u16(0xffff)]
        let fixed = cat(parts)
        precondition(fixed.count == 78)
        return box(codec, cat([fixed] + children))
    }

    static func videoTrak(id: Int32, codec: String = "hvc1", width: UInt16, height: UInt16, entryChildren: [Data] = [], extra: [Data] = []) -> Data {
        let stsd = box("stsd", cat([zeros(4), u32(1), visualSampleEntry(codec, width: width, height: height, children: entryChildren)]))
        let mdia = box("mdia", [mdhd(timescale: 30000, duration: 150_000), hdlr("vide"),
                                box("minf", [box("stbl", [stsd])])])
        return box("trak", [tkhd(trackID: id), mdia] + extra)
    }

    static func audioTrak(id: Int32) -> Data {
        box("trak", [tkhd(trackID: id), box("mdia", [mdhd(timescale: 48000, duration: 240_000), hdlr("soun")])])
    }

    static func metaTrak(id: Int32) -> Data {
        box("trak", [tkhd(trackID: id), box("mdia", [mdhd(timescale: 1000, duration: 5000), hdlr("meta")])])
    }

    static func sv3d(yaw: Double = 0, bounds: (UInt32, UInt32, UInt32, UInt32) = (0, 0, 0, 0)) -> Data {
        let prhd = box("prhd", cat([zeros(4), i32(Int32(yaw * 65536)), i32(0), i32(0)]))
        let equi = box("equi", cat([zeros(4), u32(bounds.0), u32(bounds.1), u32(bounds.2), u32(bounds.3)]))
        return box("sv3d", [box("svhd", zeros(5)), box("proj", [prhd, equi])])
    }

    static func st3d(_ mode: UInt8) -> Data { box("st3d", cat([zeros(4), u8(mode)])) }

    /// A whole file: ftyp, a fake mdat, then moov (camera files often put moov last).
    static func file(tracks: [Data], udta: Data? = nil) -> Data {
        var children: [Data] = [mvhd(timescale: 1000, duration: 5000)]
        children.append(contentsOf: tracks)
        if let udta { children.append(udta) }
        let moov = box("moov", children)
        return cat([box("ftyp", cat([Data("isom".utf8), zeros(4)])), box("mdat", zeros(64)), moov])
    }
}
