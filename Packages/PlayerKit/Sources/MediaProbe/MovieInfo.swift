import Foundation

/// What the moov box says about a file, before any format decision.
public struct MovieInfo: Sendable, Equatable {
    public var timescale: UInt32 = 0
    public var duration: UInt64 = 0
    /// Seconds since 1904-01-01, as written in mvhd.
    public var creationTime: UInt64 = 0
    public var videoTracks: [VideoTrackInfo] = []
    public var audioTrackCount = 0
    /// Handler types of tracks that are neither video nor audio (DJI writes 'meta' tracks for djmd/dbgi).
    public var otherTrackHandlers: [String] = []
    /// Four-char codes of boxes found in moov/udta (camd, ©mod, ...), for detection and the file-info sheet.
    public var userDataTypes: [String] = []
    /// Printable strings found in udta (camera model names often live here).
    public var userDataStrings: [String] = []
    /// True when a Spherical V1 uuid box declared the video spherical.
    public var sphericalV1: Bool = false
    public var sphericalV1Stereo: StereoMode?

    public var durationSeconds: Double { timescale == 0 ? 0 : Double(duration) / Double(timescale) }

    public var creationDate: Date? {
        guard creationTime > 0 else { return nil }
        // 1904-01-01 to 1970-01-01 is 2,082,844,800 s.
        return Date(timeIntervalSince1970: TimeInterval(creationTime) - 2_082_844_800)
    }
}

public enum MovieParser {
    /// Spherical Video V1 uuid: ffcc8263-f855-4a93-8814-587a02521fdd
    static let sphericalV1UUID: [UInt8] = [0xff, 0xcc, 0x82, 0x63, 0xf8, 0x55, 0x4a, 0x93,
                                           0x88, 0x14, 0x58, 0x7a, 0x02, 0x52, 0x1f, 0xdd]

    /// Parses a moov *payload* (as returned by `BoxParser.readMovieBox`).
    public static func parse(moov data: Data) -> MovieInfo {
        var info = MovieInfo()
        let all = 0..<data.count
        for box in BoxParser.children(of: data, in: all) {
            switch box.type {
            case "mvhd": parseMvhd(data, box.payload, into: &info)
            case "trak": parseTrak(data, box.payload, into: &info)
            case "udta": parseUdta(data, box.payload, into: &info)
            default: break
            }
        }
        return info
    }

    static func parseMvhd(_ data: Data, _ r: Range<Int>, into info: inout MovieInfo) {
        var c = ByteCursor(data, offset: r.lowerBound, end: r.upperBound)
        guard let version = c.u8(), c.skip(3) else { return }
        if version == 1 {
            guard let ct = c.u64(), c.skip(8), let ts = c.u32(), let dur = c.u64() else { return }
            info.creationTime = ct; info.timescale = ts; info.duration = dur
        } else {
            guard let ct = c.u32(), c.skip(4), let ts = c.u32(), let dur = c.u32() else { return }
            info.creationTime = UInt64(ct); info.timescale = ts; info.duration = UInt64(dur)
        }
    }

    static func parseTrak(_ data: Data, _ r: Range<Int>, into info: inout MovieInfo) {
        var trackID: Int32 = 0
        if let tkhd = BoxParser.child("tkhd", of: data, in: r) {
            var c = ByteCursor(data, offset: tkhd.payload.lowerBound, end: tkhd.payload.upperBound)
            if let version = c.u8(), c.skip(3) {
                _ = c.skip(version == 1 ? 16 : 8)
                trackID = c.i32() ?? 0
            }
        }
        guard let mdia = BoxParser.child("mdia", of: data, in: r) else { return }
        var handler = ""
        if let hdlr = BoxParser.child("hdlr", of: data, in: mdia.payload) {
            var c = ByteCursor(data, offset: hdlr.payload.lowerBound, end: hdlr.payload.upperBound)
            if c.skip(8) { handler = c.fourCC() ?? "" }
        }
        var timescale: UInt32 = 0
        var duration: UInt64 = 0
        if let mdhd = BoxParser.child("mdhd", of: data, in: mdia.payload) {
            var c = ByteCursor(data, offset: mdhd.payload.lowerBound, end: mdhd.payload.upperBound)
            if let version = c.u8(), c.skip(3) {
                if version == 1 {
                    if c.skip(16), let ts = c.u32(), let d = c.u64() { timescale = ts; duration = d }
                } else {
                    if c.skip(8), let ts = c.u32(), let d = c.u32() { timescale = ts; duration = UInt64(d) }
                }
            }
        }
        // Spherical V1 lives in a uuid box directly under trak.
        for box in BoxParser.children(of: data, in: r) where box.type == "uuid" {
            parseSphericalV1(data, box.payload, into: &info)
        }
        switch handler {
        case "vide":
            guard let stsd = BoxParser.find(["minf", "stbl", "stsd"], in: data, range: mdia.payload),
                  var track = parseVisualSampleEntry(data, stsd.payload) else { return }
            track.trackID = trackID
            track.timescale = timescale
            track.duration = duration
            info.videoTracks.append(track)
        case "soun":
            info.audioTrackCount += 1
        default:
            info.otherTrackHandlers.append(handler)
        }
    }

    static func parseVisualSampleEntry(_ data: Data, _ stsd: Range<Int>) -> VideoTrackInfo? {
        // stsd: version/flags (4), entry_count (4), then sample entries (boxes).
        let entries = BoxParser.children(of: data, in: (stsd.lowerBound + 8)..<stsd.upperBound)
        guard let entry = entries.first else { return nil }
        var c = ByteCursor(data, offset: entry.payload.lowerBound, end: entry.payload.upperBound)
        // SampleEntry (8) + pre_defined/reserved (16) then width, height.
        guard c.skip(24), let w = c.u16(), let h = c.u16() else { return nil }
        var track = VideoTrackInfo(trackID: 0, codec: entry.type, width: Int(w), height: Int(h),
                                   timescale: 0, duration: 0, sphericalV2: nil, stereo3D: nil,
                                   hasMultiviewExtension: false, appleProjection: nil)
        // VisualSampleEntry is 78 bytes; child boxes (hvcC, sv3d, st3d, vexu, ...) follow.
        let childStart = entry.payload.lowerBound + 78
        guard childStart <= entry.payload.upperBound else { return track }
        for child in BoxParser.children(of: data, in: childStart..<entry.payload.upperBound) {
            switch child.type {
            case "sv3d": track.sphericalV2 = parseSv3d(data, child.payload)
            case "st3d": track.stereo3D = parseSt3d(data, child.payload)
            case "vexu":
                track.hasMultiviewExtension = true
                track.appleProjection = parseAppleProjection(data, child.payload)
            default: break
            }
        }
        return track
    }

    static func parseSt3d(_ data: Data, _ r: Range<Int>) -> StereoMode? {
        var c = ByteCursor(data, offset: r.lowerBound, end: r.upperBound)
        guard c.skip(4), let mode = c.u8() else { return nil }
        switch mode {
        case 0: return .mono
        case 1: return .topBottom
        case 2: return .sideBySide
        default: return nil
        }
    }

    static func parseSv3d(_ data: Data, _ r: Range<Int>) -> SphericalV2? {
        guard let proj = BoxParser.child("proj", of: data, in: r) else { return nil }
        var result = SphericalV2(projection: .unknown(""), yawDegrees: 0, pitchDegrees: 0, rollDegrees: 0, bounds: (0, 0, 0, 0))
        for box in BoxParser.children(of: data, in: proj.payload) {
            var c = ByteCursor(data, offset: box.payload.lowerBound, end: box.payload.upperBound)
            switch box.type {
            case "prhd":
                guard c.skip(4), let y = c.i32(), let p = c.i32(), let rl = c.i32() else { continue }
                result.yawDegrees = Double(y) / 65536
                result.pitchDegrees = Double(p) / 65536
                result.rollDegrees = Double(rl) / 65536
            case "equi":
                result.projection = .equirect
                guard c.skip(4), let t = c.u32(), let b = c.u32(), let l = c.u32(), let rt = c.u32() else { continue }
                let s = Double(UInt64(1) << 32)
                result.bounds = (Double(t) / s, Double(b) / s, Double(l) / s, Double(rt) / s)
            case "cbmp": result.projection = .cubemap
            case "mshp": result.projection = .mesh
            default:
                if case .unknown = result.projection { result.projection = .unknown(box.type) }
            }
        }
        return result
    }

    /// APMP stores the projection in vexu/proj/prji as a four-char kind.
    /// (guess) Box layout from WWDC25 session 297 notes; AVFoundation's projectionKind is
    /// the authoritative source at runtime and this is only a fallback/hint.
    static func parseAppleProjection(_ data: Data, _ r: Range<Int>) -> String? {
        guard let prji = BoxParser.find(["proj", "prji"], in: data, range: r) else { return nil }
        var c = ByteCursor(data, offset: prji.payload.lowerBound, end: prji.payload.upperBound)
        guard c.skip(4) else { return nil }
        return c.fourCC()
    }

    static func parseSphericalV1(_ data: Data, _ r: Range<Int>, into info: inout MovieInfo) {
        guard r.count > 16 else { return }
        let uuid = [UInt8](data[(data.startIndex + r.lowerBound)..<(data.startIndex + r.lowerBound + 16)])
        guard uuid == sphericalV1UUID else { return }
        let xml = String(decoding: data[(data.startIndex + r.lowerBound + 16)..<(data.startIndex + r.upperBound)], as: UTF8.self)
        if xml.range(of: "<GSpherical:Spherical>true", options: .caseInsensitive) != nil {
            info.sphericalV1 = true
        }
        if xml.range(of: "top-bottom", options: .caseInsensitive) != nil {
            info.sphericalV1Stereo = .topBottom
        } else if xml.range(of: "left-right", options: .caseInsensitive) != nil {
            info.sphericalV1Stereo = .sideBySide
        }
    }

    static func parseUdta(_ data: Data, _ r: Range<Int>, into info: inout MovieInfo) {
        for box in BoxParser.children(of: data, in: r) {
            info.userDataTypes.append(box.type)
            // Collect short printable runs; camera model names tend to appear verbatim.
            let bytes = data[(data.startIndex + box.payload.lowerBound)..<(data.startIndex + min(box.payload.upperBound, box.payload.lowerBound + 512))]
            var run = [UInt8]()
            func flush() {
                if run.count >= 4 { info.userDataStrings.append(String(decoding: run, as: UTF8.self)) }
                run.removeAll()
            }
            for b in bytes {
                if b >= 0x20 && b < 0x7f { run.append(b) } else { flush() }
            }
            flush()
        }
    }
}
