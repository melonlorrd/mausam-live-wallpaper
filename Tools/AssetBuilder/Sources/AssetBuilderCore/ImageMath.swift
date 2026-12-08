import Foundation

/// Greyscale image operations for `night_lights.png` (docs/assets.md, Night lights). Values are 0...1.
public enum ImageMath {
    /// Bilinear resample. Horizontally the image wraps (longitude); vertically it clamps.
    public static func resample(_ source: [Float], width: Int, height: Int, toWidth: Int, toHeight: Int) -> [Float] {
        var out = [Float](repeating: 0, count: toWidth * toHeight)
        let sx = Double(width) / Double(toWidth), sy = Double(height) / Double(toHeight)
        for y in 0..<toHeight {
            let fy = min(max((Double(y) + 0.5) * sy - 0.5, 0), Double(height - 1))
            let y0 = Int(fy), y1 = min(y0 + 1, height - 1)
            let ty = Float(fy - Double(y0))
            for x in 0..<toWidth {
                let fx = (Double(x) + 0.5) * sx - 0.5
                let x0f = fx.rounded(.down)
                let tx = Float(fx - x0f)
                let x0 = ((Int(x0f) % width) + width) % width, x1 = (x0 + 1) % width
                let top = source[y0 * width + x0] * (1 - tx) + source[y0 * width + x1] * tx
                let bottom = source[y1 * width + x0] * (1 - tx) + source[y1 * width + x1] * tx
                out[y * toWidth + x] = top * (1 - ty) + bottom * ty
            }
        }
        return out
    }

    /// Normalised Gaussian kernel over ±ceil(3σ).
    public static func gaussianKernel(sigma: Double) -> [Float] {
        let radius = Int((3 * sigma).rounded(.up))
        let weights = (-radius...radius).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        let total = weights.reduce(0, +)
        return weights.map { Float($0 / total) }
    }

    /// Separable Gaussian blur, wrapping horizontally and clamping vertically.
    public static func blur(_ image: [Float], width: Int, height: Int, sigma: Double) -> [Float] {
        let kernel = gaussianKernel(sigma: sigma)
        let radius = kernel.count / 2
        var horizontal = [Float](repeating: 0, count: image.count)
        for y in 0..<height {
            for x in 0..<width {
                var sum: Float = 0
                for (i, w) in kernel.enumerated() {
                    let sx = ((x + i - radius) % width + width) % width
                    sum += image[y * width + sx] * w
                }
                horizontal[y * width + x] = sum
            }
        }
        var out = [Float](repeating: 0, count: image.count)
        for y in 0..<height {
            for x in 0..<width {
                var sum: Float = 0
                for (i, w) in kernel.enumerated() {
                    let sy = min(max(y + i - radius, 0), height - 1)
                    sum += horizontal[sy * width + x] * w
                }
                out[y * width + x] = sum
            }
        }
        return out
    }

    /// `out = pow(in, gamma)`: with gamma > 1 faint rural light falls away and cities remain.
    public static func curve(_ image: [Float], gamma: Float) -> [Float] {
        image.map { pow(min(max($0, 0), 1), gamma) }
    }
}
