import Foundation
import LensKit
import MediaProbe
import MediaSource
import PlaybackEngine

// Phase 0 spike CLI (macOS). Usage:
//   swift run -c release spike probe <file>...
//   swift run -c release spike bench <file> [--seconds 10] [--modes A,B1,B2]
//   swift run -c release spike corpus <folder> [--seconds 5]
// Paste the output into docs/spike.md.

let usage = """
usage:
  spike probe <file>...                       print what MediaProbe detects
  spike bench <file> [--seconds N] [--modes A,B1,B2]
                                              decode as fast as possible, report fps vs real time
  spike corpus <folder> [--seconds N]         probe + bench every clip in a folder
"""

func option(_ name: String, in args: [String]) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func positional(_ args: [String]) -> [String] {
    var out: [String] = []
    var skip = false
    for a in args {
        if skip { skip = false; continue }
        if a.hasPrefix("--") { skip = true; continue }
        out.append(a)
    }
    return out
}

func describe(_ d: MediaDescriptor, _ source: LocalFileSource) -> String {
    var lines = ["\(source.displayName)"]
    lines.append("  layout:   \(d.layout)  stereo: \(d.stereo)  proxy: \(d.isProxy)")
    lines.append("  camera:   \(d.camera?.displayName ?? "unknown")  profile: \(LensProfiles.profile(for: d.camera).model)")
    lines.append("  duration: \(String(format: "%.2f", d.durationSeconds)) s  captured: \(d.captureDate.map { "\($0)" } ?? "?")")
    for t in d.videoTracks {
        lines.append("  track \(t.trackID): \(t.codec) \(t.width)x\(t.height) sv3d=\(t.sphericalV2 != nil) st3d=\(String(describing: t.stereo3D)) vexu=\(t.hasMultiviewExtension) prji=\(t.appleProjection ?? "-")")
    }
    for kind in [SidecarKind.proxy, .calibration, .partnerLens] {
        if let s = source.sidecar(kind) { lines.append("  sidecar \(kind): \(s.displayName)") }
    }
    lines.append("  why:      \(d.reason)")
    return lines.joined(separator: "\n")
}

func modes(for d: MediaDescriptor, requested: String?) -> [BackendKind] {
    if let requested {
        return requested.split(separator: ",").compactMap { BackendKind(rawValue: String($0)) }
    }
    if case .dualFisheye(.twoTracks) = d.layout { return [.dualReader, .compositor] }
    return [.singleTrack]
}

func bench(_ url: URL, seconds: Double, modesArg: String?) async {
    let source = LocalFileSource(url: url)
    do {
        let d = try await MediaProbe.probe(source)
        print(describe(d, source))
        var ids: (Int32, Int32)?
        if case let .dualFisheye(.twoTracks(f, b)) = d.layout { ids = (f, b) }
        for kind in modes(for: d, requested: modesArg) {
            do {
                let r = try await DecodeBenchmark.run(url: url, kind: kind, maxSeconds: seconds, lensTrackIDs: ids)
                print("  bench    \(r)")
            } catch {
                print("  bench    \(kind.label) failed: \(error)")
            }
        }
    } catch {
        print("\(url.lastPathComponent): probe failed: \(error)")
    }
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { print(usage); exit(2) }
let rest = Array(args.dropFirst())
let seconds = Double(option("--seconds", in: rest) ?? "") ?? 10

switch command {
case "probe":
    for path in positional(rest) {
        let source = LocalFileSource(url: URL(filePath: path))
        do {
            print(describe(try await MediaProbe.probe(source), source))
        } catch {
            print("\(path): probe failed: \(error)")
        }
    }
case "bench":
    guard let path = positional(rest).first else { print(usage); exit(2) }
    print("OS: \(ProcessInfo.processInfo.operatingSystemVersionString), thermal \(ProcessInfo.processInfo.thermalState.rawValue)")
    await bench(URL(filePath: path), seconds: seconds, modesArg: option("--modes", in: rest))
case "corpus":
    guard let folder = positional(rest).first else { print(usage); exit(2) }
    let exts: Set<String> = ["osv", "insv", "lrv", "mp4", "mov"]
    let urls = (FileManager.default.enumerator(at: URL(filePath: folder), includingPropertiesForKeys: nil)?
        .compactMap { $0 as? URL } ?? [])
        .filter { exts.contains($0.pathExtension.lowercased()) }
        .sorted { $0.path < $1.path }
    print("Device: \(ProcessInfo.processInfo.operatingSystemVersionString), \(urls.count) clips")
    for url in urls {
        await bench(url, seconds: seconds, modesArg: option("--modes", in: rest))
        print("")
    }
default:
    print(usage)
    exit(2)
}
