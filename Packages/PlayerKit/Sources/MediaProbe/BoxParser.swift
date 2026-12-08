import Foundation
import MediaSource

/// One ISO-BMFF box: type plus the byte range of its payload within the parent buffer.
public struct Box: Sendable {
    public var type: String
    /// Payload range (after the size/type header), relative to `data.startIndex`.
    public var payload: Range<Int>
}

public enum BoxParseError: Error, Sendable, Equatable {
    case noMovieBox
    case truncated
    case tooLarge(Int64)
}

/// Minimal ISO-BMFF parser: enough to read the moov box of MP4/MOV camera files.
public enum BoxParser {
    /// Container boxes whose payload is a plain list of child boxes.
    static let containers: Set<String> = ["moov", "trak", "mdia", "minf", "stbl", "edts", "udta", "dinf", "sv3d", "proj", "vexu", "eyes", "mvex"]

    /// Lists the boxes directly inside `range` of `data`.
    public static func children(of data: Data, in range: Range<Int>) -> [Box] {
        var boxes: [Box] = []
        var cursor = ByteCursor(data, offset: range.lowerBound, end: range.upperBound)
        while cursor.remaining >= 8 {
            let start = cursor.offset - data.startIndex
            guard let size32 = cursor.u32(), let type = cursor.fourCC() else { break }
            var headerSize = 8
            var size = Int(size32)
            if size32 == 1 {
                guard let big = cursor.u64(), big <= UInt64(Int.max) else { break }
                size = Int(big)
                headerSize = 16
            } else if size32 == 0 {
                size = range.upperBound - start
            }
            guard size >= headerSize, start + size <= range.upperBound else { break }
            boxes.append(Box(type: type, payload: (start + headerSize)..<(start + size)))
            guard cursor.skip(size - headerSize) else { break }
        }
        return boxes
    }

    public static func child(_ type: String, of data: Data, in range: Range<Int>) -> Box? {
        children(of: data, in: range).first { $0.type == type }
    }

    /// Walks a path like ["mdia", "minf", "stbl", "stsd"].
    public static func find(_ path: [String], in data: Data, range: Range<Int>) -> Box? {
        var current = range
        var found: Box?
        for type in path {
            guard let box = child(type, of: data, in: current) else { return nil }
            found = box
            current = box.payload
        }
        return found
    }

    /// Reads top-level box headers through the source and returns the whole moov payload.
    /// Never reads sample data, so it works the same over a byte-range network source.
    public static func readMovieBox(from source: any MediaSource, maxMoovBytes: Int64 = 64 << 20) async throws -> Data {
        var offset: Int64 = 0
        let fileSize = source.byteCount ?? Int64.max
        while offset + 8 <= fileSize {
            let header = try await source.read(range: offset..<(offset + 16))
            guard header.count >= 8 else { break }
            var c = ByteCursor(header)
            guard let size32 = c.u32(), let type = c.fourCC() else { break }
            var size = Int64(size32)
            var headerSize: Int64 = 8
            if size32 == 1 {
                guard let big = c.u64() else { throw BoxParseError.truncated }
                size = Int64(clamping: big)
                headerSize = 16
            } else if size32 == 0 {
                size = fileSize - offset
            }
            guard size >= headerSize else { throw BoxParseError.truncated }
            if type == "moov" {
                let payloadSize = size - headerSize
                guard payloadSize <= maxMoovBytes else { throw BoxParseError.tooLarge(payloadSize) }
                let start = offset + headerSize
                let payload = try await source.read(range: start..<(start + payloadSize))
                guard Int64(payload.count) == payloadSize else { throw BoxParseError.truncated }
                return payload
            }
            offset += size
        }
        throw BoxParseError.noMovieBox
    }
}
