
//
//  ASCIIMetalView.swift
//  ASCIIRendering
//
//  Wraps an MTKView and drives animation using an ASCIIRenderer.
//  The renderer fills a brightness grid each frame; a Metal shader
//  renders the letter "O" at each grid cell tinted by that brightness.
//

import SwiftUI
import MetalKit
import CoreText
import simd

// MARK: - Uniforms (must match the Metal struct)

private struct Uniforms {
    var gridSize: SIMD2<UInt32>
    var cellSize: SIMD2<Float>
    var viewSize: SIMD2<Float>
}

// MARK: - MTKView coordinator

final class ASCIIMetalCoordinator: NSObject, MTKViewDelegate {

    // Renderer can be swapped at runtime
    var renderer: ASCIIRenderer

    private var device:        MTLDevice
    private var commandQueue:  MTLCommandQueue
    private var pipeline:      MTLRenderPipelineState?
    private var brightTexture: MTLTexture?

    private var startTime:     Date = Date()
    private var lastViewSize:  CGSize = .zero

    init(device: MTLDevice, renderer: ASCIIRenderer) {
        self.device       = device
        self.renderer     = renderer
        self.commandQueue = device.makeCommandQueue()!
        super.init()
        buildPipeline()
    }

    // Build render pipeline from the .metal shader
    private func buildPipeline() {
        guard let lib = device.makeDefaultLibrary() else {
            print("ASCIIMetalView: no default metal library")
            return
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction   = lib.makeFunction(name: "ascii_vert")
        desc.fragmentFunction = lib.makeFunction(name: "ascii_frag")
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm

        pipeline = try? device.makeRenderPipelineState(descriptor: desc)
    }

    // Rebuild the brightness texture when grid dimensions change
    private func rebuildTexture(columns: Int, rows: Int) {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r32Float,
            width:  columns,
            height: rows,
            mipmapped: false)
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        brightTexture = device.makeTexture(descriptor: desc)
    }

    // MTKViewDelegate - called when view changes size
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        lastViewSize = size
        // Recalculate grid to keep cells roughly square (assuming ~2:1 char aspect)
        let scale   = view.window?.backingScaleFactor ?? 2.0
        let pts     = CGSize(width: size.width / scale, height: size.height / scale)
        let cols    = max(1, Int(pts.width  / 10))   // ~10pt per cell wide
        let rows    = max(1, Int(pts.height / 18))   // ~18pt per cell tall
        renderer.resize(columns: cols, rows: rows)
        rebuildTexture(columns: cols, rows: rows)
    }

    // MTKViewDelegate - called each frame
    func draw(in view: MTKView) {
        guard let pipeline,
              let brightTexture,
              let drawable = view.currentDrawable,
              let rpd      = view.currentRenderPassDescriptor,
              let buf      = commandQueue.makeCommandBuffer() else { return }

        let time = Float(Date().timeIntervalSince(startTime))

        // 1. Update CPU-side brightness grid
        renderer.update(time: time)

        // 2. Upload brightness data to GPU texture
        let cols = renderer.columns
        let rows = renderer.rows
        renderer.brightness.withUnsafeBytes { ptr in
            brightTexture.replace(
                region:      MTLRegionMake2D(0, 0, cols, rows),
                mipmapLevel: 0,
                withBytes:   ptr.baseAddress!,
                bytesPerRow: cols * MemoryLayout<Float>.size)
        }

        // 3. Build uniforms
        let drawSize  = view.drawableSize
        let cellW     = Float(drawSize.width)  / Float(cols)
        let cellH     = Float(drawSize.height) / Float(rows)
        var uniforms  = Uniforms(
            gridSize: SIMD2(UInt32(cols), UInt32(rows)),
            cellSize: SIMD2(cellW, cellH),
            viewSize: SIMD2(Float(drawSize.width), Float(drawSize.height)))

        // 4. Encode render pass
        let enc = buf.makeRenderCommandEncoder(descriptor: rpd)!
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 0)
        enc.setFragmentTexture(brightTexture, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()

        buf.present(drawable)
        buf.commit()
    }
}

// MARK: - SwiftUI wrapper

struct ASCIIMetalView: UIViewRepresentable {

    var renderer: ASCIIRenderer

    func makeCoordinator() -> ASCIIMetalCoordinator {
        let device = MTLCreateSystemDefaultDevice()!
        return ASCIIMetalCoordinator(device: device, renderer: renderer)
    }

    func makeUIView(context: Context) -> MTKView {
        let device  = MTLCreateSystemDefaultDevice()!
        let view    = MTKView(frame: .zero, device: device)
        view.delegate            = context.coordinator
        view.preferredFramesPerSecond = 60
        view.clearColor          = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.colorPixelFormat    = .bgra8Unorm
        view.isPaused            = false
        view.enableSetNeedsDisplay = false
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        // Swap renderer when the parent view changes its selection
        context.coordinator.renderer = renderer
        // Resize immediately so the texture matches the new renderer's grid
        let size = uiView.drawableSize
        if size != .zero {
            context.coordinator.mtkView(uiView, drawableSizeWillChange: size)
        }
    }
}
