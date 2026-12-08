import AVFoundation

/// The one place the engine creates AVURLAssets.
public enum MediaAsset {
    /// Camera extensions AVFoundation does not recognise although the files are plain MP4/QuickTime.
    /// Without the MIME override, loading tracks fails with -11828 "Cannot Open" (seen on Insta360
    /// .insv and .lrv during the Phase 0 spike).
    static let mp4Extensions: Set<String> = ["insv", "lrv", "osv"]

    public static func make(url: URL) -> AVURLAsset {
        var options: [String: Any] = [AVURLAssetPreferPreciseDurationAndTimingKey: false]
        if mp4Extensions.contains(url.pathExtension.lowercased()) {
            options[AVURLAssetOverrideMIMETypeKey] = "video/mp4"
        }
        return AVURLAsset(url: url, options: options)
    }
}
