import AVFoundation
import LensKit
import MediaProbe
import MediaSource
import Observation
import PlaybackEngine
import SphereRenderer
import SwiftUI
import ViewControl

/// Phase 0 spike player: open one clip, pick a decode back-end, look around, read the numbers.
/// Not the product UI; the design-canvas screens replace this in Phase 1.
@MainActor
@Observable
final class SpikePlayerModel {
    let look = LookController()
    let renderer: SphereRenderer?
    #if os(iOS)
    @ObservationIgnored private lazy var gyro = GyroSource(controller: look)
    #endif

    var descriptor: MediaDescriptor?
    var backend: BackendKind = .singleTrack
    var availableBackends: [BackendKind] = [.singleTrack]
    var isPlaying = false
    var status = "Open a clip to start"
    var statsLine = ""
    var benchLines: [String] = []
    var benchRunning = false
    var gyroOn = false
    var useProxy = false
    var hasProxy = false

    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var accessedURL: URL?
    @ObservationIgnored private var provider: (any FrameProvider)?
    @ObservationIgnored private var statsTimer: Timer?

    init() {
        renderer = SphereRenderer(look: look)
        if renderer == nil { status = "Metal is unavailable on this device" }
        statsTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStats() }
        }
    }

    // MARK: Opening

    func open(_ url: URL) async {
        accessedURL?.stopAccessingSecurityScopedResource()
        accessedURL = url.startAccessingSecurityScopedResource() ? url : nil
        self.url = url
        let source = LocalFileSource(url: url)
        hasProxy = source.sidecar(.proxy) != nil
        #if os(iOS)
        // Suki's decision: iPhone and iPad play the .LRV proxy by default when one exists.
        useProxy = hasProxy
        #else
        useProxy = false
        #endif
        await load(source: source)
    }

    func setUseProxy(_ on: Bool) async {
        guard let url else { return }
        useProxy = on
        await load(source: LocalFileSource(url: url))
    }

    private func load(source original: LocalFileSource) async {
        let source = (useProxy ? original.sidecar(.proxy) as? LocalFileSource : nil) ?? original
        do {
            let d = try await MediaProbe.probe(source)
            descriptor = d
            if case .dualFisheye(.twoTracks) = d.layout {
                availableBackends = [.compositor, .dualReader]
                if !availableBackends.contains(backend) { backend = .compositor }
            } else {
                availableBackends = [.singleTrack]
                backend = .singleTrack
            }
            renderer?.profile = LensProfiles.profile(for: d.camera)
            look.reset()
            look.setInitialView(yawDegrees: d.initialYawDegrees, pitchDegrees: d.initialPitchDegrees)
            status = "\(source.displayName) · \(d.reason)"
            try await startBackend(url: source.url, descriptor: d)
        } catch {
            status = "Could not open \(source.displayName): \(error)"
        }
    }

    func switchBackend(_ kind: BackendKind) async {
        guard let url, let descriptor, kind != backend || provider == nil else { return }
        backend = kind
        let source = (useProxy ? LocalFileSource(url: url).sidecar(.proxy)?.url : nil) ?? url
        try? await startBackend(url: source, descriptor: descriptor)
    }

    private func startBackend(url: URL, descriptor d: MediaDescriptor) async throws {
        provider?.pause()
        renderer?.frameProvider = nil
        renderer?.reset()
        let asset = MediaAsset.make(url: url)
        var effective = d
        let p: any FrameProvider
        switch (backend, d.layout) {
        case (.compositor, .dualFisheye(.twoTracks(let f, let b))):
            let player = try await PlayerBackend(asset: asset, kind: .compositor, lensTrackIDs: (f, b))
            // The compositor packs front|back side by side into one frame.
            effective.layout = .dualFisheye(.sideBySide(frontIsLeft: true))
            p = player
        case (.dualReader, .dualFisheye(.twoTracks(let f, let b))):
            p = try await DualReaderBackend(asset: asset, lensTrackIDs: (f, b))
        default:
            p = try await PlayerBackend(asset: asset, kind: .singleTrack)
        }
        if let track = try await asset.loadTracks(withMediaType: .video).first,
           let player = p as? PlayerBackend {
            player.nominalFrameRate = Double(try await track.load(.nominalFrameRate))
        }
        provider = p
        renderer?.descriptor = effective
        renderer?.frameProvider = p
        p.play()
        isPlaying = true
    }

    // MARK: Transport

    func togglePlay() {
        guard let provider else { return }
        if provider.isPlaying { provider.pause() } else { provider.play() }
        isPlaying = provider.isPlaying
    }

    func seek(fraction: Double) async {
        guard let provider else { return }
        let t = CMTimeMultiplyByFloat64(provider.duration, multiplier: fraction)
        await provider.seek(to: t, exact: true)
    }

    var progress: Double {
        guard let provider else { return 0 }
        let d = CMTimeGetSeconds(provider.duration)
        return d > 0 ? CMTimeGetSeconds(provider.currentTime) / d : 0
    }

    // MARK: Gyro

    func setGyro(_ on: Bool) {
        gyroOn = on
        #if os(iOS)
        if on { gyro.start() } else { gyro.stop() }
        #endif
    }

    // MARK: Stats and benchmark

    private func refreshStats() {
        guard let renderer, provider != nil else { return }
        let s = renderer.stats
        let thermal = ["nominal", "fair", "serious", "critical"][min(3, ProcessInfo.processInfo.thermalState.rawValue)]
        statsLine = String(format: "%@ · %.1f video fps · %d missed ticks · %.0f MB · thermal %@",
                           backend.label, s.videoFPS, s.droppedFrames, DecodeBenchmark.residentMB(), thermal)
    }

    func runBenchmark() async {
        guard let url, let descriptor, !benchRunning else { return }
        provider?.pause()
        isPlaying = false
        benchRunning = true
        benchLines = ["Benchmarking \(url.lastPathComponent)…"]
        var ids: (Int32, Int32)?
        if case let .dualFisheye(.twoTracks(f, b)) = descriptor.layout { ids = (f, b) }
        let kinds: [BackendKind] = ids == nil ? [.singleTrack] : [.dualReader, .compositor]
        var lines: [String] = []
        for kind in kinds {
            do {
                let r = try await DecodeBenchmark.run(url: url, kind: kind, maxSeconds: 10, lensTrackIDs: ids)
                lines.append(r.description)
            } catch {
                lines.append("\(kind.label) failed: \(error)")
            }
            benchLines = lines
        }
        benchRunning = false
    }
}
