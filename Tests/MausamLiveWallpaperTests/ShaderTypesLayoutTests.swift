import Foundation
import Metal
import Testing
@testable import MausamLiveWallpaper

/// Swift mirrors must match `Common.h` byte for byte: sizes from docs/rendering.md, and every field
/// offset as reported by the Metal compiler itself.
@Suite struct ShaderTypesLayoutTests {
    /// Struct name, Swift stride, and (field, Swift offset) in declaration order.
    struct Layout {
        var name: String
        var stride: Int
        var fields: [(String, Int?)]
    }

    static let layouts: [Layout] = [
        Layout(name: "Particle", stride: MemoryLayout<Particle>.stride, fields: [
            ("position", MemoryLayout<Particle>.offset(of: \.position)),
            ("previous", MemoryLayout<Particle>.offset(of: \.previous)),
            ("age", MemoryLayout<Particle>.offset(of: \.age)),
            ("lifetime", MemoryLayout<Particle>.offset(of: \.lifetime)),
            ("seed", MemoryLayout<Particle>.offset(of: \.seed)),
            ("_pad", MemoryLayout<Particle>.offset(of: \._pad)),
        ]),
        Layout(name: "FrameUniforms", stride: MemoryLayout<FrameUniforms>.stride, fields: [
            ("time", MemoryLayout<FrameUniforms>.offset(of: \.time)),
            ("dt", MemoryLayout<FrameUniforms>.offset(of: \.dt)),
            ("fieldBlend", MemoryLayout<FrameUniforms>.offset(of: \.fieldBlend)),
            ("sceneFade", MemoryLayout<FrameUniforms>.offset(of: \.sceneFade)),
            ("velocityScale", MemoryLayout<FrameUniforms>.offset(of: \.velocityScale)),
            ("regionSize", MemoryLayout<FrameUniforms>.offset(of: \.regionSize)),
            ("regionCenter", MemoryLayout<FrameUniforms>.offset(of: \.regionCenter)),
            ("gridSize", MemoryLayout<FrameUniforms>.offset(of: \.gridSize)),
            ("gridSpacing", MemoryLayout<FrameUniforms>.offset(of: \.gridSpacing)),
            ("trailFade", MemoryLayout<FrameUniforms>.offset(of: \.trailFade)),
            ("particleAlpha", MemoryLayout<FrameUniforms>.offset(of: \.particleAlpha)),
            ("lineWidthPixels", MemoryLayout<FrameUniforms>.offset(of: \.lineWidthPixels)),
            ("sunElevation", MemoryLayout<FrameUniforms>.offset(of: \.sunElevation)),
            ("sunAzimuth", MemoryLayout<FrameUniforms>.offset(of: \.sunAzimuth)),
            ("cloudOpacity", MemoryLayout<FrameUniforms>.offset(of: \.cloudOpacity)),
            ("coastlineOpacity", MemoryLayout<FrameUniforms>.offset(of: \.coastlineOpacity)),
            ("particleCount", MemoryLayout<FrameUniforms>.offset(of: \.particleCount)),
            ("frameIndex", MemoryLayout<FrameUniforms>.offset(of: \.frameIndex)),
        ]),
        Layout(name: "DisplayUniforms", stride: MemoryLayout<DisplayUniforms>.stride, fields: [
            ("regionUVScale", MemoryLayout<DisplayUniforms>.offset(of: \.regionUVScale)),
            ("drawableSize", MemoryLayout<DisplayUniforms>.offset(of: \.drawableSize)),
            ("trailSize", MemoryLayout<DisplayUniforms>.offset(of: \.trailSize)),
        ]),
    ]

    @Test func stridesMatchSpec() {
        #expect(MemoryLayout<Particle>.stride == 32)
        #expect(MemoryLayout<FrameUniforms>.stride == 88)
        #expect(MemoryLayout<DisplayUniforms>.stride == 24)
    }

    @Test func metalAgreesOnSizesAndOffsets() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }  // no GPU: nothing to compare
        let resources = try #require(ResourceLocator.locate(override: nil, executableURL: nil))
        let common = try String(contentsOf: resources.appendingPathComponent("Shaders/Common.h"), encoding: .utf8)

        // One kernel writes sizeof and every offsetof, in the order of `layouts`.
        var lines: [String] = []
        for layout in Self.layouts {
            lines.append("out[i++] = sizeof(\(layout.name));")
            for (field, _) in layout.fields {
                lines.append("out[i++] = __builtin_offsetof(\(layout.name), \(field));")
            }
        }
        let probe = """
        #include "Common.h"
        kernel void layoutProbe(device uint *out [[buffer(0)]], uint id [[thread_position_in_grid]]) {
            if (id != 0) return;
            uint i = 0;
            \(lines.joined(separator: "\n    "))
        }
        """
        let source = ShaderSource.inliningCommon(probe, fileName: "LayoutProbe.metal", common: common)
        let library = try await device.makeLibrary(source: source, options: nil)
        let function = try #require(library.makeFunction(name: "layoutProbe"))
        let pipeline = try await device.makeComputePipelineState(function: function)
        let count = lines.count
        let buffer = try #require(device.makeBuffer(length: count * 4, options: .storageModeShared))
        let queue = try #require(device.makeCommandQueue())
        let commands = try #require(queue.makeCommandBuffer())
        let encoder = try #require(commands.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(buffer, offset: 0, index: 0)
        encoder.dispatchThreads(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        encoder.endEncoding()
        commands.commit()
        await commands.completed()

        let metal = Array(UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: UInt32.self), count: count))
        var index = 0
        for layout in Self.layouts {
            #expect(Int(metal[index]) == layout.stride, "sizeof(\(layout.name))")
            index += 1
            for (field, swiftOffset) in layout.fields {
                #expect(Int(metal[index]) == swiftOffset, "\(layout.name).\(field)")
                index += 1
            }
        }
    }
}
