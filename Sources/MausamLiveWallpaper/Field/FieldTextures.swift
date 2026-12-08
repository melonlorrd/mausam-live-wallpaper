import Accelerate
import Metal
import QuartzCore
import os

/// One clock for every pass, the field timeline and wallpaper snapshots.
enum AppClock {
    static let start = CACurrentMediaTime()
    static var now: Double { CACurrentMediaTime() - start }
}

/// The shared `wind0/wind1` (`.rg16Float`) and `cloud0/cloud1` (`.rgba16Float`) grid textures
/// (docs/weather-data.md, Field builder). Row 0 is the north grid row. Updated only when data changes.
@MainActor
final class FieldTextures {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "field")
    private let device: MTLDevice
    private(set) var wind0: MTLTexture?
    private(set) var wind1: MTLTexture?
    private(set) var cloud0: MTLTexture?
    private(set) var cloud1: MTLTexture?
    private(set) var columns = 0
    private(set) var rows = 0

    init(device: MTLDevice) {
        self.device = device
    }

    /// `wind` arrays hold interleaved (u, v), `cloud` arrays (low, mid, high, precipitation), [row][column].
    func upload(columns: Int, rows: Int, wind0 w0: [Float], wind1 w1: [Float], cloud0 c0: [Float], cloud1 c1: [Float]) {
        if columns != self.columns || rows != self.rows || wind0 == nil {
            guard allocate(columns: columns, rows: rows) else { return }
        }
        guard let wind0, let wind1, let cloud0, let cloud1 else { return }
        replace(wind0, with: w0, channels: 2)
        replace(wind1, with: w1, channels: 2)
        replace(cloud0, with: c0, channels: 4)
        replace(cloud1, with: c1, channels: 4)
    }

    private func allocate(columns: Int, rows: Int) -> Bool {
        func make(_ format: MTLPixelFormat) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: columns, height: rows, mipmapped: false)
            descriptor.usage = .shaderRead
            return device.makeTexture(descriptor: descriptor)
        }
        guard let w0 = make(.rg16Float), let w1 = make(.rg16Float), let c0 = make(.rgba16Float), let c1 = make(.rgba16Float) else {
            logger.error("Could not allocate field textures \(columns)x\(rows)")
            return false
        }
        (wind0, wind1, cloud0, cloud1) = (w0, w1, c0, c1)
        (self.columns, self.rows) = (columns, rows)
        logger.info("Field textures \(columns)x\(rows)")
        return true
    }

    private func replace(_ texture: MTLTexture, with values: [Float], channels: Int) {
        let count = texture.width * texture.height * channels
        guard values.count == count else {
            logger.error("Field upload size mismatch: \(values.count) values for \(count)")
            return
        }
        // Float16 is unavailable on Intel Macs, so convert with vImage.
        var halves = [UInt16](repeating: 0, count: count)
        values.withUnsafeBufferPointer { source in
            halves.withUnsafeMutableBufferPointer { destination in
                var src = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: source.baseAddress), height: 1,
                                        width: vImagePixelCount(count), rowBytes: count * 4)
                var dst = vImage_Buffer(data: destination.baseAddress, height: 1, width: vImagePixelCount(count), rowBytes: count * 2)
                vImageConvert_PlanarFtoPlanar16F(&src, &dst, vImage_Flags(kvImageNoFlags))
            }
        }
        let bytesPerRow = texture.width * channels * 2
        halves.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            texture.replace(region: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0,
                            withBytes: base, bytesPerRow: bytesPerRow)
        }
    }
}
