import AssetBuilderCore
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// AssetBuilder land   <input.geojson> <output.png>
// AssetBuilder lights <input image>   <output.png>
// Both outputs are 4096 x 2048 equirectangular 8-bit greyscale (docs/assets.md).

let width = 4096, height = 2048

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("AssetBuilder: \(message)\n".utf8))
    exit(1)
}

func writePNG(_ bytes: [UInt8], width: Int, height: Int, to path: String) {
    let data = Data(bytes) as CFData
    guard let provider = CGDataProvider(data: data),
          let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                              provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
          let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fail("cannot write \(path)") }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fail("cannot write \(path)") }
}

/// A greyscale 8-bit context whose memory row 0 is the top (north) of the image.
func greyContext(width: Int, height: Int) -> CGContext {
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    else { fail("cannot create a \(width) x \(height) context") }
    return context
}

func bytes(of context: CGContext) -> [UInt8] {
    guard let data = context.data else { fail("context has no data") }
    return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: context.width * context.height))
}

// MARK: land

/// Every polygon as rings of (lon, lat); MultiPolygons are flattened into their polygons.
func polygons(fromGeoJSON path: String) -> [[[(Double, Double)]]] {
    guard let data = FileManager.default.contents(atPath: path),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let features = root["features"] as? [[String: Any]] else { fail("cannot read GeoJSON \(path)") }
    func ring(_ raw: Any) -> [(Double, Double)] {
        (raw as? [[Double]] ?? []).compactMap { $0.count >= 2 ? ($0[0], $0[1]) : nil }
    }
    var result: [[[(Double, Double)]]] = []
    for feature in features {
        guard let geometry = feature["geometry"] as? [String: Any], let type = geometry["type"] as? String else { continue }
        switch type {
        case "Polygon":
            result.append((geometry["coordinates"] as? [Any] ?? []).map(ring))
        case "MultiPolygon":
            for polygon in geometry["coordinates"] as? [Any] ?? [] { result.append((polygon as? [Any] ?? []).map(ring)) }
        default:
            continue
        }
    }
    return result
}

func buildLand(input: String, output: String) {
    let shapes = polygons(fromGeoJSON: input)
    let context = greyContext(width: width, height: height)
    context.setShouldAntialias(false)
    context.setAllowsAntialiasing(false)
    context.setFillColor(gray: 1, alpha: 1)
    // CoreGraphics y grows upwards, so latitude maps directly: -90 at the bottom, +90 at the top.
    for polygon in shapes {
        let path = CGMutablePath()
        for ring in polygon where ring.count >= 3 {
            path.addLines(between: ring.map { CGPoint(x: ($0.0 + 180) / 360 * Double(width), y: ($0.1 + 90) / 180 * Double(height)) })
            path.closeSubpath()
        }
        context.addPath(path)
        context.fillPath(using: .evenOdd)
    }
    let land = bytes(of: context).map { $0 > 127 }
    let landFraction = Double(land.filter { $0 }.count) / Double(land.count)
    print(String(format: "land: %d polygons, %.1f%% of pixels are land", shapes.count, landFraction * 100))
    let signed = DistanceField.signedDistance(land: land, width: width, height: height, pad: 64)
    writePNG(DistanceField.encode(signed), width: width, height: height, to: output)
    print("wrote \(output)")
}

// MARK: lights

func buildLights(input: String, output: String) {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: input) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fail("cannot read image \(input)") }
    // Drawing into a grey context converts RGB to greyscale at the source size; resampling follows.
    let full = greyContext(width: image.width, height: image.height)
    full.interpolationQuality = .none
    full.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let grey = bytes(of: full).map { Float($0) / 255 }
    var lights = ImageMath.resample(grey, width: image.width, height: image.height, toWidth: width, toHeight: height)
    lights = ImageMath.blur(lights, width: width, height: height, sigma: 1.5)
    lights = ImageMath.curve(lights, gamma: 1.4)
    writePNG(lights.map { UInt8(min(max($0 * 255, 0), 255).rounded()) }, width: width, height: height, to: output)
    print("lights: \(image.width) x \(image.height) source; wrote \(output)")
}

let arguments = CommandLine.arguments
guard arguments.count == 4 else { fail("usage: AssetBuilder land|lights <input> <output.png>") }
switch arguments[1] {
case "land": buildLand(input: arguments[2], output: arguments[3])
case "lights": buildLights(input: arguments[2], output: arguments[3])
default: fail("unknown command \(arguments[1]); use land or lights")
}
