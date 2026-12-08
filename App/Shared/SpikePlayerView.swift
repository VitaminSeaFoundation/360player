import PlaybackEngine
import SphereRenderer
import SwiftUI
import UniformTypeIdentifiers

/// Phase 0 spike screen. Deliberately plain: the product UI from the design canvas comes in Phase 1.
struct SpikePlayerView: View {
    @State private var model = SpikePlayerModel()
    @State private var importing = false
    @State private var lastDrag: CGSize = .zero
    @State private var lastMagnification: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let contentTypes: [UTType] = [
        .movie, .mpeg4Movie, .quickTimeMovie,
        UTType(filenameExtension: "insv") ?? .data,
        UTType(filenameExtension: "lrv") ?? .data,
        UTType(filenameExtension: "osv") ?? .data,
    ]

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                if let renderer = model.renderer {
                    SphereView(renderer: renderer)
                        .ignoresSafeArea()
                        .gesture(dragGesture(height: geo.size.height))
                        .simultaneousGesture(magnifyGesture)
                        .onTapGesture(count: 2) { model.look.reset() }
                } else {
                    Color.black
                }
                controls
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.contentTypes) { result in
            if case .success(let url) = result { Task { await model.open(url) } }
        }
        .onChange(of: reduceMotion, initial: true) { _, on in model.look.setReduceMotion(on) }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in await model.open(url) } }
            }
            return true
        }
        #if os(macOS)
        .focusable()
        .onKeyPress(.space) { model.togglePlay(); return .handled }
        .onKeyPress(.leftArrow) { model.look.pan(yaw: 0.1, pitch: 0); return .handled }
        .onKeyPress(.rightArrow) { model.look.pan(yaw: -0.1, pitch: 0); return .handled }
        .onKeyPress(.upArrow) { model.look.pan(yaw: 0, pitch: 0.1); return .handled }
        .onKeyPress(.downArrow) { model.look.pan(yaw: 0, pitch: -0.1); return .handled }
        #endif
    }

    private func dragGesture(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let delta = CGSize(width: value.translation.width - lastDrag.width,
                                   height: value.translation.height - lastDrag.height)
                lastDrag = value.translation
                model.look.drag(delta: SIMD2(Float(delta.width), Float(delta.height)), viewHeight: Float(height))
            }
            .onEnded { value in
                lastDrag = .zero
                model.look.endDrag(velocity: SIMD2(Float(value.velocity.width), Float(value.velocity.height)),
                                   viewHeight: Float(height))
            }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                model.look.zoom(scale: Float(value.magnification / lastMagnification))
                lastMagnification = value.magnification
            }
            .onEnded { _ in lastMagnification = 1 }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.status).font(.caption).lineLimit(2)
            if !model.statsLine.isEmpty {
                Text(model.statsLine).font(.caption.monospacedDigit())
            }
            ForEach(model.benchLines, id: \.self) { line in
                Text(line).font(.caption2.monospaced()).textSelection(.enabled)
            }
            HStack(spacing: 12) {
                Button("Open…") { importing = true }
                Button(model.isPlaying ? "Pause" : "Play") { model.togglePlay() }
                    .disabled(model.descriptor == nil)
                if model.availableBackends.count > 1 {
                    Picker("Engine", selection: Binding(get: { model.backend },
                                                        set: { k in Task { await model.switchBackend(k) } })) {
                        ForEach(model.availableBackends) { Text($0.label).tag($0) }
                    }
                    .fixedSize()
                }
                if model.hasProxy {
                    Toggle("Proxy", isOn: Binding(get: { model.useProxy },
                                                  set: { on in Task { await model.setUseProxy(on) } }))
                        .fixedSize()
                }
                #if os(iOS)
                Toggle("Gyro", isOn: Binding(get: { model.gyroOn }, set: { model.setGyro($0) }))
                    .fixedSize()
                #endif
                Button(model.benchRunning ? "Benchmarking…" : "Benchmark") { Task { await model.runBenchmark() } }
                    .disabled(model.descriptor == nil || model.benchRunning)
            }
            .buttonStyle(.glass)
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .padding()
    }
}
