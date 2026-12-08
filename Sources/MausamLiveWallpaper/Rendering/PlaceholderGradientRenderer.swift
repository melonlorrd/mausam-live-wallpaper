import MetalKit
import QuartzCore
import os

/// Pipeline for the Milestone 1 placeholder gradient (`Resources/Shaders/Gradient.metal`), shared by
/// every display. Replaced by the composite pass in task 2.5.
@MainActor
final class GradientPass {
    private let device: MTLDevice
    private let pixelFormat: MTLPixelFormat
    /// Nil until shaders are compiled; views clear to the background colour meanwhile.
    private(set) var pipeline: MTLRenderPipelineState?

    init(device: MTLDevice, pixelFormat: MTLPixelFormat) {
        self.device = device
        self.pixelFormat = pixelFormat
    }

    /// On failure the previous pipeline stays in use.
    func rebuild(from library: ShaderLibrary) throws {
        guard let vertex = library.makeFunction("gradientVertex"),
              let fragment = library.makeFunction("gradientFragment") else {
            throw ShaderLibrary.CompileError(file: "Gradient.metal", message: "gradientVertex or gradientFragment missing")
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// Draws the gradient for the current moment; does nothing until the pipeline exists.
    func encode(into encoder: MTLRenderCommandEncoder) {
        guard let pipeline else { return }
        var time = Float(AppClock.now)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&time, length: MemoryLayout<Float>.size, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}

/// Per-display delegate drawing the gradient, or only the clear colour before shaders are ready.
@MainActor
final class PlaceholderGradientRenderer: NSObject, MTKViewDelegate {
    private let commandQueue: MTLCommandQueue
    private let pass: GradientPass
    private let windDebug: WindDebugPass?

    /// Frames drawn so far; read by the `--dev` frame log to verify that pausing stops rendering.
    private(set) var frameCount = 0

    init?(device: MTLDevice, pass: GradientPass, windDebug: WindDebugPass?) {
        guard let queue = device.makeCommandQueue() else { return nil }
        commandQueue = queue
        self.pass = pass
        self.windDebug = windDebug
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let descriptor = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let buffer = commandQueue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        if windDebug?.encode(into: encoder, frameIndex: UInt32(truncatingIfNeeded: frameCount)) != true {
            pass.encode(into: encoder)
        }
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
        frameCount += 1
    }
}
