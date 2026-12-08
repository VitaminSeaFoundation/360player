import Foundation

/// Kinds of companion file a clip may have next to it.
public enum SidecarKind: Sendable, Hashable {
    /// Insta360 low-resolution proxy (.LRV).
    case proxy
    /// Per-unit lens calibration (Insta360 X5 writes `MISC/<name>.insv.pb`).
    case calibration
    /// The other lens of an older split-lens Insta360 recording.
    case partnerLens
}

/// Where a clip's bytes come from. v1 only has `LocalFileSource`; HTTP, HLS and
/// network-share sources slot in here later without touching the engine or renderer.
public protocol MediaSource: Sendable {
    /// Name shown in the UI.
    var displayName: String { get }
    /// URL AVFoundation can open (file URL now, http(s) later).
    var url: URL { get }
    /// Total size in bytes, when known.
    var byteCount: Int64? { get }
    /// Reads a byte range. Probing only ever uses this, so it can run over HTTP later.
    func read(range: Range<Int64>) async throws -> Data
    /// A companion file, or nil when there is none or the source cannot list siblings.
    func sidecar(_ kind: SidecarKind) -> (any MediaSource)?
}

public enum MediaSourceError: Error, Sendable, Equatable {
    case outOfRange
    case unreadable(String)
}
