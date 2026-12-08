import ImageIO
import Metal
import os

/// `land_sdf.png` and `night_lights.png` (docs/assets.md): global equirectangular `.r8Unorm` textures.
/// Missing or unreadable files fall back to 1 x 1 placeholders (sea everywhere, no lights) so the
/// app still runs.
@MainActor
final class StaticTextures {
    let landSDF: MTLTexture
    let nightLights: MTLTexture

    init?(device: MTLDevice, resources: URL) {
        let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "assets")
        func load(_ name: String, placeholder: UInt8) -> MTLTexture? {
            if let texture = Self.loadGrey(resources.appendingPathComponent(name), device: device) { return texture }
            logger.error("\(name, privacy: .public) unavailable, using a placeholder")
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 1, height: 1, mipmapped: false)
            descriptor.usage = .shaderRead
            guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
            var value = placeholder
            texture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &value, bytesPerRow: 1)
            return texture
        }
        // 0 = deep sea in the distance field; 0 = no light.
        guard let land = load("land_sdf.png", placeholder: 0), let lights = load("night_lights.png", placeholder: 0) else { return nil }
        (landSDF, nightLights) = (land, lights)
        logger.info("Static textures \(land.width)x\(land.height) \(land.pixelFormat.rawValue), \(lights.width)x\(lights.height)")
    }

    /// Decodes an 8-bit grey PNG straight into a shared buffer and returns a linear texture over that buffer:
    /// one copy of the pixels, no staging. `MTKTextureLoader` left about 40 MB of decode and staging memory
    /// in the footprint for the two 4096 x 2048 maps (docs/performance.md, task 6.2). Drawing in the image's
    /// own colour space keeps the stored values unconverted.
    nonisolated static func loadGrey(_ url: URL, device: MTLDevice) -> MTLTexture? {
        let noCache = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, noCache),
              let image = CGImageSourceCreateImageAtIndex(source, 0, noCache),
              image.bitsPerPixel == 8, let space = image.colorSpace, space.model == .monochrome else { return nil }
        let width = image.width, height = image.height
        let alignment = device.minimumLinearTextureAlignment(for: .r8Unorm)
        let bytesPerRow = (width + alignment - 1) / alignment * alignment
        guard let buffer = device.makeBuffer(length: bytesPerRow * height, options: .storageModeShared),
              let context = CGContext(data: buffer.contents(), width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        return buffer.makeTexture(descriptor: descriptor, offset: 0, bytesPerRow: bytesPerRow)
    }
}
