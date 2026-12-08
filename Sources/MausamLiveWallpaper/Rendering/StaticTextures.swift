import MetalKit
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
        let loader = MTKTextureLoader(device: device)
        func load(_ name: String, placeholder: UInt8) -> MTLTexture? {
            let url = resources.appendingPathComponent(name)
            do {
                return try loader.newTexture(URL: url, options: [
                    .SRGB: false, .generateMipmaps: false,
                    .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
                    .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue),
                ])
            } catch {
                logger.error("\(name, privacy: .public) unavailable, using a placeholder: \(error.localizedDescription, privacy: .public)")
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 1, height: 1, mipmapped: false)
                descriptor.usage = .shaderRead
                guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
                var value = placeholder
                texture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &value, bytesPerRow: 1)
                return texture
            }
        }
        // 0 = deep sea in the distance field; 0 = no light.
        guard let land = load("land_sdf.png", placeholder: 0), let lights = load("night_lights.png", placeholder: 0) else { return nil }
        (landSDF, nightLights) = (land, lights)
        logger.info("Static textures \(land.width)x\(land.height) \(land.pixelFormat.rawValue), \(lights.width)x\(lights.height)")
    }
}
