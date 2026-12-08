import MetalKit
import QuartzCore
import os

/// Temporary renderer for task 1.2: a dark vertical gradient that drifts slowly.
/// Its shader is embedded because `ShaderLibrary` and `Resources/Shaders` arrive in task 1.5;
/// this file is replaced then.
@MainActor
final class PlaceholderGradientRenderer: NSObject, MTKViewDelegate {
    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut { float4 position [[position]]; float2 uv; };

    // Full-screen triangle; uv.y is 0 at the top of the screen.
    vertex VertexOut gradientVertex(uint vid [[vertex_id]]) {
        float2 p = float2((vid << 1) & 2, vid & 2);
        VertexOut out;
        out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
        out.uv = float2(p.x, 1.0 - p.y);
        return out;
    }

    fragment float4 gradientFragment(VertexOut in [[stage_in]], constant float &time [[buffer(0)]]) {
        // One full colour cycle takes about two minutes.
        float phase = 0.5 + 0.5 * sin(time * 0.05);
        float3 top = mix(float3(0.02, 0.04, 0.10), float3(0.05, 0.03, 0.10), phase);
        float3 bottom = mix(float3(0.05, 0.09, 0.15), float3(0.04, 0.12, 0.13), phase);
        float3 colour = mix(top, bottom, in.uv.y);
        // Interleaved gradient noise dither (D13) to avoid banding on dark gradients.
        float ign = fract(52.9829189 * fract(dot(in.position.xy, float2(0.06711056, 0.00583715))));
        colour += (ign - 0.5) / 255.0;
        return float4(colour, 1.0);
    }
    """

    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "renderer")
    private let commandQueue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let startTime = CACurrentMediaTime()

    /// Frames drawn so far; read by the `--dev` frame log to verify that pausing stops rendering.
    private(set) var frameCount = 0

    init?(device: MTLDevice, pixelFormat: MTLPixelFormat) {
        guard let queue = device.makeCommandQueue() else { return nil }
        commandQueue = queue
        do {
            let library = try device.makeLibrary(source: Self.shaderSource, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "gradientVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "gradientFragment")
            descriptor.colorAttachments[0].pixelFormat = pixelFormat
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            Logger(subsystem: AppInfo.loggerSubsystem, category: "renderer")
                .error("Gradient pipeline failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let descriptor = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let buffer = commandQueue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        var time = Float(CACurrentMediaTime() - startTime)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&time, length: MemoryLayout<Float>.size, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
        frameCount += 1
    }
}
