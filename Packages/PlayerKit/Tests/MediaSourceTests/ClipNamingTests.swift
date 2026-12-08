import Foundation
import Testing
@testable import MediaSource

struct ClipNamingTests {
    @Test func parsesInsta360Original() throws {
        let n = try #require(ClipNaming.parseInsta360("VID_20250314_101500_00_012.insv"))
        #expect(n.prefix == "VID")
        #expect(n.date == "20250314")
        #expect(n.time == "101500")
        #expect(n.lensField == "00")
        #expect(n.sequence == "012")
        #expect(n.clipKey == "20250314_101500_012")
    }

    @Test func parsesProPrefixAndCalibrationSidecar() throws {
        let n = try #require(ClipNaming.parseInsta360("PRO_VID_20250314_101500_00_012.insv.pb"))
        #expect(n.prefix == "PRO_VID")
        #expect(n.fileExtension == "insv.pb")
    }

    @Test func rejectsUnrelatedNames() {
        #expect(ClipNaming.parseInsta360("holiday.mp4") == nil)
        #expect(ClipNaming.parseDJI("IMG_0001.MOV") == nil)
    }

    @Test func parsesDJI() throws {
        let n = try #require(ClipNaming.parseDJI("DJI_20250314101500_0012_D.OSV"))
        #expect(n.timestamp == "20250314101500")
        #expect(n.sequence == "0012")
        #expect(n.suffix == "D")
    }

    @Test func captureDateFromName() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        let date = try #require(ClipNaming.captureDate(fromFileName: "DJI_20250314101500_0012_D.OSV", timeZone: utc))
        #expect(date == Date(timeIntervalSince1970: 1_741_947_300))
        let same = ClipNaming.captureDate(fromFileName: "VID_20250314_101500_00_012.insv", timeZone: utc)
        #expect(same == date)
    }

    @Test func proxyCandidatesKeepCase() {
        let upper = ClipNaming.sidecarCandidates(for: "VID_20250314_101500_00_012.INSV", kind: .proxy)
        #expect(upper.first == "LRV_20250314_101500_01_012.LRV")
        let lower = ClipNaming.sidecarCandidates(for: "VID_20250314_101500_00_012.insv", kind: .proxy)
        #expect(lower.contains("LRV_20250314_101500_00_012.lrv"))
    }

    @Test func partnerLensSwapsLensField() {
        #expect(ClipNaming.sidecarCandidates(for: "VID_20200101_120000_00_001.insv", kind: .partnerLens)
                == ["VID_20200101_120000_10_001.insv"])
        #expect(ClipNaming.sidecarCandidates(for: "VID_20200101_120000_10_001.insv", kind: .partnerLens)
                == ["VID_20200101_120000_00_001.insv"])
    }

    @Test func localSourceReadsRangesAndFindsSidecars() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let main = dir.appending(path: "VID_20250314_101500_00_012.insv")
        try Data([0, 1, 2, 3, 4, 5, 6, 7]).write(to: main)
        try Data().write(to: dir.appending(path: "LRV_20250314_101500_01_012.lrv"))

        let source = LocalFileSource(url: main)
        #expect(source.byteCount == 8)
        #expect(try await source.read(range: 2..<5) == Data([2, 3, 4]))
        #expect(source.sidecar(.proxy)?.displayName == "LRV_20250314_101500_01_012.lrv")
        #expect(source.sidecar(.partnerLens) == nil)
    }
}
