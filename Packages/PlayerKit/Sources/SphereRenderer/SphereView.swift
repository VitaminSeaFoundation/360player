import MetalKit
import SwiftUI

/// SwiftUI host for the renderer's MTKView.
#if os(macOS)
public struct SphereView: NSViewRepresentable {
    let renderer: SphereRenderer
    public init(renderer: SphereRenderer) { self.renderer = renderer }

    public func makeNSView(context: Context) -> MTKView {
        let view = MTKView()
        renderer.configure(view)
        return view
    }

    public func updateNSView(_ view: MTKView, context: Context) {}
}
#else
public struct SphereView: UIViewRepresentable {
    let renderer: SphereRenderer
    public init(renderer: SphereRenderer) { self.renderer = renderer }

    public func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        renderer.configure(view)
        return view
    }

    public func updateUIView(_ view: MTKView, context: Context) {}
}
#endif
