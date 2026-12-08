import Testing
@testable import AssetBuilderCore

@Suite struct DistanceFieldTests {
    @Test func matchesBruteForceOnARandomGrid() {
        let width = 37, height = 23
        var generator = SystemRandomNumberGenerator()
        let feature = (0..<(width * height)).map { _ in Int.random(in: 0..<20, using: &generator) == 0 }
        let fast = DistanceField.squaredDistance(to: feature, width: width, height: height)
        for y in 0..<height {
            for x in 0..<width {
                var best = Float.infinity
                for fy in 0..<height { for fx in 0..<width where feature[fy * width + fx] {
                    best = min(best, Float((x - fx) * (x - fx) + (y - fy) * (y - fy)))
                } }
                if best.isFinite { #expect(fast[y * width + x] == best) }
            }
        }
    }

    @Test func signsAndZeroCrossing() {
        // Left half land, right half sea, 8 x 1.
        let land = (0..<8).map { $0 < 4 }
        let signed = DistanceField.signedDistance(land: land, width: 8, height: 1, pad: 8)
        #expect(signed[3] == 0.5 && signed[4] == -0.5)  // either side of the coastline
        #expect(signed[0] > 0 && signed[7] < 0)
    }

    @Test func wrapsAcrossTheAntimeridian() {
        // Land only in the first column: the last column is one pixel away across ±180°.
        let width = 16
        let land = (0..<width).map { $0 == 0 }
        let signed = DistanceField.signedDistance(land: land, width: width, height: 1, pad: 8)
        #expect(signed[width - 1] == -0.5)
        #expect(signed[1] == -0.5)
    }

    @Test func encodingMatchesSpec() {
        #expect(DistanceField.encode([0, 32, -32, 100, -100, 1]) == [128, 255, 0, 255, 0, 132])
    }
}

@Suite struct ImageMathTests {
    @Test func kernelIsNormalised() {
        let kernel = ImageMath.gaussianKernel(sigma: 1.5)
        #expect(kernel.count == 11)
        #expect(abs(kernel.reduce(0, +) - 1) < 1e-5)
    }

    @Test func blurKeepsBrightnessAndWraps() {
        // Far from the top and bottom (which clamp), right at the west edge (which wraps).
        let width = 20, height = 30
        var image = [Float](repeating: 0, count: width * height)
        image[15 * width + 0] = 1
        let blurred = ImageMath.blur(image, width: width, height: height, sigma: 1.5)
        #expect(abs(blurred.reduce(0, +) - 1) < 1e-4)
        #expect(blurred[15 * width + width - 1] > 0.05)  // spread across ±180° to the east edge
        #expect(abs(blurred[15 * width + width - 1] - blurred[15 * width + 1]) < 1e-6)  // symmetric
    }

    @Test func resampleOfAConstantIsConstantAndHalvingAverages() {
        let constant = ImageMath.resample([Float](repeating: 0.25, count: 64), width: 8, height: 8, toWidth: 4, toHeight: 4)
        #expect(constant.allSatisfy { abs($0 - 0.25) < 1e-6 })
        let row: [Float] = [0, 1, 0, 1]
        let half = ImageMath.resample(row, width: 4, height: 1, toWidth: 2, toHeight: 1)
        #expect(half.allSatisfy { abs($0 - 0.5) < 1e-6 })
    }

    @Test func curveDimsFaintLight() {
        let out = ImageMath.curve([0, 0.1, 1], gamma: 1.4)
        #expect(out[0] == 0 && out[2] == 1 && out[1] < 0.1)
    }
}
