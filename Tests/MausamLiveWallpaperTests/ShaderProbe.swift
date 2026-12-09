import Foundation
import Metal
import Testing
@testable import MausamLiveWallpaper

/// A one-kernel compute probe compiled against the real `Common.h`, for testing shader helpers from Swift.
/// The kernel reads `input` at buffer 0, writes one `Output` per thread at buffer 1 and, when given,
/// gets `uniforms` at buffer 2.
struct ShaderProbe {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState

    /// nil without a Metal device, so GPU tests pass trivially on machines without one.
    init?(kernel name: String, source: String) async throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let shaders = try #require(ResourceLocator.locate(override: nil, executableURL: nil))
            .appendingPathComponent("Shaders")
        let common = try String(contentsOf: shaders.appendingPathComponent("Common.h"), encoding: .utf8)
        let library = try await device.makeLibrary(
            source: ShaderSource.inliningCommon(source, fileName: "Probe.metal", common: common), options: nil)
        pipeline = try await device.makeComputePipelineState(function: try #require(library.makeFunction(name: name)))
        (self.device, self.queue) = (device, queue)
    }

    func run<Input, Output>(_ input: [Input], uniforms: Data? = nil, as _: Output.Type) async throws -> [Output] {
        let inputBuffer = try #require(input.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) })
        let outputBuffer = try #require(device.makeBuffer(length: input.count * MemoryLayout<Output>.stride))
        let commands = try #require(queue.makeCommandBuffer())
        let encoder = try #require(commands.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(inputBuffer, offset: 0, index: 0)
        encoder.setBuffer(outputBuffer, offset: 0, index: 1)
        if let uniforms {
            uniforms.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: uniforms.count, index: 2) }
        }
        encoder.dispatchThreads(MTLSize(width: input.count, height: 1, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        encoder.endEncoding()
        commands.commit()
        await commands.completed()
        let results = outputBuffer.contents().assumingMemoryBound(to: Output.self)
        return Array(UnsafeBufferPointer(start: results, count: input.count))
    }
}
