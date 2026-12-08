/// Signed distance fields for `land_sdf.png` (docs/assets.md, Land distance field).
public enum DistanceField {
    /// Squared Euclidean distance from every pixel to the nearest `true` pixel (Felzenszwalb–Huttenlocher,
    /// two separable 1D passes). Pixels with no feature anywhere get a large value.
    public static func squaredDistance(to feature: [Bool], width: Int, height: Int) -> [Float] {
        let infinity = Float(width * width + height * height + 1)
        var grid = feature.map { $0 ? 0 : infinity }
        var column = [Float](repeating: 0, count: height)
        for x in 0..<width {
            for y in 0..<height { column[y] = grid[y * width + x] }
            let out = transform1D(column)
            for y in 0..<height { grid[y * width + x] = out[y] }
        }
        var row = [Float](repeating: 0, count: width)
        for y in 0..<height {
            for x in 0..<width { row[x] = grid[y * width + x] }
            let out = transform1D(row)
            for x in 0..<width { grid[y * width + x] = out[x] }
        }
        return grid
    }

    /// 1D squared distance transform of sampled function `f` (lower envelope of parabolas).
    static func transform1D(_ f: [Float]) -> [Float] {
        let n = f.count
        guard n > 0 else { return [] }
        var d = [Float](repeating: 0, count: n)
        var v = [Int](repeating: 0, count: n)
        var z = [Float](repeating: 0, count: n + 1)
        var k = 0
        z[0] = -.infinity
        z[1] = .infinity
        for q in 1..<n {
            var s: Float
            repeat {
                let p = v[k]
                s = ((f[q] + Float(q * q)) - (f[p] + Float(p * p))) / Float(2 * q - 2 * p)
                if s <= z[k] { k -= 1 } else { break }
            } while k >= 0
            k += 1
            v[k] = q
            z[k] = s
            z[k + 1] = .infinity
        }
        k = 0
        for q in 0..<n {
            while z[k + 1] < Float(q) { k += 1 }
            let p = v[k]
            d[q] = Float((q - p) * (q - p)) + f[p]
        }
        return d
    }

    /// Signed distance in pixels to the coastline, positive on land, wrapping horizontally (the map
    /// continues across ±180°). `pad` columns from the opposite edge are added on each side, which is
    /// exact for distances up to `pad`; larger distances are clamped by the encoding anyway.
    public static func signedDistance(land: [Bool], width: Int, height: Int, pad: Int) -> [Float] {
        let paddedWidth = width + 2 * pad
        var padded = [Bool](repeating: false, count: paddedWidth * height)
        for y in 0..<height {
            for x in 0..<paddedWidth {
                let source = ((x - pad) % width + width) % width
                padded[y * paddedWidth + x] = land[y * width + source]
            }
        }
        let toLand = squaredDistance(to: padded, width: paddedWidth, height: height)
        let toSea = squaredDistance(to: padded.map { !$0 }, width: paddedWidth, height: height)
        var result = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let i = y * paddedWidth + x + pad
                // Half a pixel puts the zero crossing on the boundary between land and sea pixels.
                result[y * width + x] = padded[i] ? toSea[i].squareRoot() - 0.5 : -(toLand[i].squareRoot() - 0.5)
            }
        }
        return result
    }

    /// `byte = clamp(128 + signedDistancePixels * 4, 0, 255)`: ±32 px spans the byte range.
    public static func encode(_ signed: [Float]) -> [UInt8] {
        signed.map { UInt8(min(max((128 + $0 * 4).rounded(), 0), 255)) }
    }
}
