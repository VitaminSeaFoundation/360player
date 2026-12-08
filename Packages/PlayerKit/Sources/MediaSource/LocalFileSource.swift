import Foundation

/// A file on a local volume, card or folder the user opened.
public struct LocalFileSource: MediaSource {
    public let url: URL
    public let byteCount: Int64?

    public init(url: URL) {
        self.url = url
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        self.byteCount = size.map(Int64.init)
    }

    public var displayName: String { url.lastPathComponent }

    public func read(range: Range<Int64>) async throws -> Data {
        guard range.lowerBound >= 0 else { throw MediaSourceError.outOfRange }
        let handle: FileHandle
        do { handle = try FileHandle(forReadingFrom: url) } catch {
            throw MediaSourceError.unreadable(error.localizedDescription)
        }
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(range.lowerBound))
        let data = try handle.read(upToCount: Int(range.count)) ?? Data()
        return data
    }

    public func sidecar(_ kind: SidecarKind) -> (any MediaSource)? {
        let directory = url.deletingLastPathComponent()
        let candidates = ClipNaming.sidecarCandidates(for: url.lastPathComponent, kind: kind)
        let fm = FileManager.default
        for relative in candidates {
            let candidate = directory.appending(path: relative)
            if fm.fileExists(atPath: candidate.path(percentEncoded: false)) {
                return LocalFileSource(url: candidate)
            }
        }
        return nil
    }
}
