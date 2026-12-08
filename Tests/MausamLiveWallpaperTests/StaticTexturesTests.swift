import Foundation
import Metal
import MetalKit
import Testing
@testable import MausamLiveWallpaper

/// Task 6.2: the buffer-backed loader must give exactly the values `MTKTextureLoader` gave.
@Suite struct StaticTexturesTests {
    private func bytes(_ texture: MTLTexture, device: MTLDevice) async throws -> [UInt8] {
        let queue = try #require(device.makeCommandQueue())
        let readback = try #require(device.makeBuffer(length: texture.width * texture.height, options: .storageModeShared))
        let commands = try #require(queue.makeCommandBuffer())
        let blit = try #require(commands.makeBlitCommandEncoder())
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1), to: readback,
                  destinationOffset: 0, destinationBytesPerRow: texture.width, destinationBytesPerImage: texture.width * texture.height)
        blit.endEncoding()
        commands.commit()
        await commands.completed()
        return Array(UnsafeBufferPointer(start: readback.contents().assumingMemoryBound(to: UInt8.self), count: texture.width * texture.height))
    }

    @Test(arguments: ["land_sdf.png", "night_lights.png"])
    func matchesTextureLoader(_ name: String) async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let url = try #require(ResourceLocator.locate(override: nil, executableURL: nil)).appendingPathComponent(name)
        let ours = try #require(StaticTextures.loadGrey(url, device: device))
        let reference = try await MTKTextureLoader(device: device).newTexture(URL: url, options: [.SRGB: false, .generateMipmaps: false])
        #expect(ours.pixelFormat == .r8Unorm && reference.pixelFormat == .r8Unorm)
        #expect(ours.width == reference.width && ours.height == reference.height)
        #expect(try await bytes(ours, device: device) == bytes(reference, device: device))
    }
}
