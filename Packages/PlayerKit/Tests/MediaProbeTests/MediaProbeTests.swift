import Foundation
import Testing
@testable import MediaProbe
@testable import MediaSource

/// In-memory MediaSource so probing is tested exactly as it runs on files (byte ranges only).
struct DataSource: MediaSource {
    let data: Data
    let name: String
    var url: URL { URL(filePath: "/tmp/\(name)") }
    var displayName: String { name }
    var byteCount: Int64? { Int64(data.count) }
    func read(range: Range<Int64>) async throws -> Data {
        let lo = Int(range.lowerBound), hi = min(Int(range.upperBound), data.count)
        guard lo <= hi else { throw MediaSourceError.outOfRange }
        return data.subdata(in: lo..<hi)
    }
    func sidecar(_ kind: SidecarKind) -> (any MediaSource)? { nil }
}

struct MediaProbeTests {
    @Test func dualTrackOSVIsDualFisheye() async throws {
        let file = MP4.file(tracks: [MP4.videoTrak(id: 1, width: 3840, height: 3840),
                                     MP4.videoTrak(id: 2, width: 3840, height: 3840),
                                     MP4.audioTrak(id: 3), MP4.metaTrak(id: 4)])
        let d = try await MediaProbe.probe(DataSource(data: file, name: "DJI_20250314101500_0001_D.OSV"))
        #expect(d.layout == .dualFisheye(.twoTracks(frontTrackID: 1, backTrackID: 2)))
        #expect(d.camera == .genericDJI)
        #expect(d.videoTracks.count == 2)
        #expect(d.videoTracks[0].width == 3840)
        #expect(d.durationSeconds == 5)
        #expect(d.captureDate != nil)
    }

    @Test func parsesTracksAndHandlers() throws {
        let file = MP4.file(tracks: [MP4.videoTrak(id: 7, codec: "avc1", width: 1664, height: 832),
                                     MP4.audioTrak(id: 8), MP4.metaTrak(id: 9)])
        let moov = BoxParser.child("moov", of: file, in: 0..<file.count)!
        let info = MovieParser.parse(moov: file.subdata(in: moov.payload))
        #expect(info.videoTracks.count == 1)
        #expect(info.videoTracks[0].trackID == 7)
        #expect(info.videoTracks[0].codec == "avc1")
        #expect(info.videoTracks[0].timescale == 30000)
        #expect(info.videoTracks[0].durationSeconds == 5)
        #expect(info.audioTrackCount == 1)
        #expect(info.otherTrackHandlers == ["meta"])
    }

    @Test func lrvIsPackedProxy() {
        let info = MovieInfo(videoTracks: [track(width: 1664, height: 832)])
        let d = MediaProbe.detect(fileName: "LRV_20250314_101500_01_012.lrv", movie: info, hasPartnerLens: false)
        #expect(d.layout == .dualFisheye(.sideBySide(frontIsLeft: true)))
        #expect(d.isProxy)
    }

    @Test func splitLensInsta360UsesTwoFiles() {
        let info = MovieInfo(videoTracks: [track(width: 2880, height: 2880)])
        let d = MediaProbe.detect(fileName: "VID_20200101_120000_00_001.insv", movie: info, hasPartnerLens: true)
        #expect(d.layout == .dualFisheye(.twoFiles))
    }

    @Test func sphericalV2Equirect() async throws {
        let file = MP4.file(tracks: [MP4.videoTrak(id: 1, width: 5760, height: 2880,
                                                   entryChildren: [MP4.st3d(0), MP4.sv3d(yaw: 90)])])
        let d = try await MediaProbe.probe(DataSource(data: file, name: "pano.mp4"))
        #expect(d.layout == .equirect)
        #expect(d.stereo == .mono)
        #expect(d.initialYawDegrees == 90)
    }

    @Test func sphericalV2CroppedIsVR180() async throws {
        let quarter = UInt32(1) << 30
        let file = MP4.file(tracks: [MP4.videoTrak(id: 1, width: 5760, height: 2880,
                                                   entryChildren: [MP4.st3d(2), MP4.sv3d(bounds: (0, 0, quarter, quarter))])])
        let d = try await MediaProbe.probe(DataSource(data: file, name: "vr180.mp4"))
        #expect(d.layout == .halfEquirect)
        #expect(d.stereo == .sideBySide)
    }

    @Test func untagged2to1IsEquirect() {
        let d = MediaProbe.detect(fileName: "x.mp4", movie: MovieInfo(videoTracks: [track(width: 3840, height: 1920)]), hasPartnerLens: false)
        #expect(d.layout == .equirect)
    }

    @Test func ordinaryVideoIsFlat() {
        let d = MediaProbe.detect(fileName: "x.mov", movie: MovieInfo(videoTracks: [track(width: 1920, height: 1080)]), hasPartnerLens: false)
        #expect(d.layout == .flat)
    }

    @Test func multiviewWithoutTagIsVR180() {
        var t = track(width: 4096, height: 4096)
        t.hasMultiviewExtension = true
        let d = MediaProbe.detect(fileName: "x.mov", movie: MovieInfo(videoTracks: [t]), hasPartnerLens: false)
        #expect(d.layout == .halfEquirect)
        #expect(d.stereo == .multiview)
    }

    @Test func cameraModelFromUserData() {
        var info = MovieInfo()
        info.userDataStrings = ["DJI Avata 360"]
        #expect(MediaProbe.cameraModel(fileName: "a.osv", movie: info) == .djiAvata360)
    }

    @Test func truncatedInputDoesNotCrash() async {
        let file = MP4.file(tracks: [MP4.videoTrak(id: 1, width: 100, height: 50)])
        for cut in stride(from: 0, to: file.count, by: 7) {
            let info = MovieParser.parse(moov: file.prefix(cut))
            _ = info
            _ = try? await MediaProbe.probe(DataSource(data: file.prefix(cut), name: "cut.mp4"))
        }
    }

    @Test func missingMoovThrows() async {
        let data = MP4.box("ftyp", MP4.cat([Data("isom".utf8), MP4.zeros(4)]))
        await #expect(throws: BoxParseError.noMovieBox) {
            _ = try await BoxParser.readMovieBox(from: DataSource(data: data, name: "x.mp4"))
        }
    }

    private func track(width: Int, height: Int) -> VideoTrackInfo {
        VideoTrackInfo(trackID: 1, codec: "hvc1", width: width, height: height, timescale: 30000, duration: 150_000,
                       sphericalV2: nil, stereo3D: nil, hasMultiviewExtension: false, appleProjection: nil)
    }
}
