import Foundation
import MediaSource

/// Turns a media source into a `MediaDescriptor`. Reads only the moov box.
public enum MediaProbe {
    public static func probe(_ source: any MediaSource) async throws -> MediaDescriptor {
        let moov = try await BoxParser.readMovieBox(from: source)
        let movie = MovieParser.parse(moov: moov)
        let name = source.url.lastPathComponent
        var descriptor = detect(fileName: name, movie: movie,
                                hasPartnerLens: source.sidecar(.partnerLens) != nil)
        descriptor.captureDate = ClipNaming.captureDate(fromFileName: name) ?? movie.creationDate
        return descriptor
    }

    /// Pure detection rules, in the order from the engineering design. First match wins.
    public static func detect(fileName: String, movie: MovieInfo, hasPartnerLens: Bool) -> MediaDescriptor {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let tracks = movie.videoTracks
        let camera = cameraModel(fileName: fileName, movie: movie)
        func make(_ layout: SourceLayout, stereo: StereoMode = .mono, camera: CameraModel? = nil,
                  yaw: Double = 0, pitch: Double = 0, proxy: Bool = false, _ reason: String) -> MediaDescriptor {
            MediaDescriptor(layout: layout, stereo: stereo, camera: camera, videoTracks: tracks,
                            durationSeconds: movie.durationSeconds, initialYawDegrees: yaw,
                            initialPitchDegrees: pitch, isProxy: proxy, reason: reason)
        }

        // 1. Extension and track layout for camera originals.
        switch ext {
        case "osv":
            if tracks.count >= 2 {
                return make(.dualFisheye(.twoTracks(frontTrackID: tracks[0].trackID, backTrackID: tracks[1].trackID)),
                            camera: camera ?? .genericDJI, "DJI .OSV with \(tracks.count) video tracks (front = first track, guess)")
            }
        case "insv":
            if tracks.count >= 2 {
                return make(.dualFisheye(.twoTracks(frontTrackID: tracks[0].trackID, backTrackID: tracks[1].trackID)),
                            camera: camera ?? .genericInsta360, "Insta360 .INSV with two video tracks (X4 and newer)")
            }
            if tracks.count == 1, let t = tracks.first {
                if hasPartnerLens {
                    return make(.dualFisheye(.twoFiles), camera: camera ?? .genericInsta360,
                                "Insta360 split-lens .INSV with a partner file")
                }
                if t.width == 2 * t.height {
                    return make(.dualFisheye(.sideBySide(frontIsLeft: true)), camera: camera ?? .genericInsta360,
                                "Insta360 .INSV, one 2:1 track: packed dual fisheye")
                }
            }
        case "lrv":
            if tracks.count >= 1 {
                return make(.dualFisheye(.sideBySide(frontIsLeft: true)), camera: camera ?? .genericInsta360,
                            proxy: true, "Insta360 .LRV proxy: side-by-side fisheye (front = left half, guess)")
            }
        default:
            break
        }

        guard let main = tracks.first else {
            return make(.flat, "No video track")
        }

        // 2. APMP (vexu/proj/prji). AVFoundation's projectionKind overrides this at runtime.
        if let kind = main.appleProjection {
            switch kind {
            case "equi", "rect": return make(.equirect, stereo: main.hasMultiviewExtension ? .multiview : .mono, "APMP projection \(kind)")
            case "hequ": return make(.halfEquirect, stereo: main.hasMultiviewExtension ? .multiview : .mono, "APMP projection hequ")
            default: break
            }
        }

        // 3. Spherical Video V2 / V1.
        if let sv = main.sphericalV2, sv.projection == .equirect {
            let stereo = main.stereo3D ?? .mono
            let (t, b, l, r) = sv.bounds
            // VR180 is equirect cropped to the front half horizontally.
            let isHalf = (l + r) > 0.4 && t < 0.01 && b < 0.01
            return make(isHalf ? .halfEquirect : .equirect, stereo: stereo,
                        yaw: sv.yawDegrees, pitch: sv.pitchDegrees,
                        "Spherical V2 equirect\(isHalf ? " (cropped to 180)" : ""), stereo \(stereo)")
        }
        if movie.sphericalV1 {
            return make(.equirect, stereo: movie.sphericalV1Stereo ?? .mono, "Spherical V1 XML")
        }

        // 4. MV-HEVC with no projection tag: treat as VR180 (most common case), left eye.
        if main.hasMultiviewExtension {
            return make(.halfEquirect, stereo: .multiview, "MV-HEVC without projection tag: assume VR180 (guess)")
        }

        // 5. Aspect-ratio heuristics.
        let w = main.width, h = main.height
        if w == 2 * h {
            return make(.equirect, "2:1 frame with no tags: assume mono equirect")
        }
        if w == h && w >= 2048 {
            return make(.equirect, stereo: .topBottom, "1:1 frame: assume top-bottom stereo equirect (guess)")
        }
        // (Phase 1) the two-circle test on a thumbnail for untagged side-by-side fisheye goes here.
        return make(.flat, "No 360 signal: flat video")
    }

    /// Camera model from udta strings, then file naming and resolution. (guess) on the strings:
    /// confirmed against Suki's X5, X6 and Avata 360 samples in the spike.
    public static func cameraModel(fileName: String, movie: MovieInfo) -> CameraModel? {
        let haystack = movie.userDataStrings.joined(separator: " ").lowercased()
        let table: [(String, CameraModel)] = [
            ("avata 360", .djiAvata360), ("avata360", .djiAvata360),
            ("osmo 360", .djiOsmo360), ("osmo360", .djiOsmo360),
            ("insta360 x5", .insta360X5), ("x5", .insta360X5),
            ("insta360 x6", .insta360X6), ("x6", .insta360X6),
            ("insta360 x4", .insta360X4), ("x4", .insta360X4),
            ("insta360 x3", .insta360X3), ("one x2", .insta360OneX2),
        ]
        for (needle, model) in table where haystack.contains(needle) { return model }
        return nil
    }
}
