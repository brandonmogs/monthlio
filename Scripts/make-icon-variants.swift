// Dark and tinted App Icon appearances from the light 1024 image.
// The light icon is the brand glyph on a dark navy gradient; iOS 18 draws
// its own background behind the dark and tinted appearances, so both are
// the glyph alone on a transparent background, the tinted one in grey.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 5 else {
    FileHandle.standardError.write(Data("usage: make-icon-variants <light.png> <dark.png> <tinted.png> <preview.png>\n".utf8))
    exit(2)
}
guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    FileHandle.standardError.write(Data("can't read \(args[1])\n".utf8))
    exit(1)
}
let width = image.width, height = image.height
let space = CGColorSpace(name: CGColorSpace.sRGB)!
var rgbx = [UInt8](repeating: 0, count: width * height * 4)
rgbx.withUnsafeMutableBytes { buffer in
    let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
}

func pixel(_ x: Int, _ y: Int) -> (Double, Double, Double) {
    let i = (y * width + x) * 4
    return (Double(rgbx[i]), Double(rgbx[i + 1]), Double(rgbx[i + 2]))
}

// Straight (unpremultiplied) RGBA out.
var dark = [UInt8](repeating: 0, count: width * height * 4)
var tinted = [UInt8](repeating: 0, count: width * height * 4)
var glyphPixels = 0, edgePixels = 0
for y in 0..<height {
    // The background is a vertical gradient and the glyph never reaches the
    // edge, so the row's left edge is its background. The glyph is the
    // bright teal, so the green channel separates it; the brightest green
    // in the row is the glyph's own colour there (the gradient is vertical).
    let bg = pixel(2, y)
    // The reference is the 95th percentile of the row's green lift, not
    // its maximum: the glyph carries a fine grain, and a single bright
    // speck as the reference left most of the interior short of opaque.
    // Anything at four fifths of it or more is interior.
    var lifts = (0..<width).map { pixel($0, y).1 - bg.1 }.filter { $0 > 20 }.sorted()
    let reference = lifts.isEmpty ? 0.0 : lifts[Int(Double(lifts.count - 1) * 0.95)] * 0.8
    for x in 0..<width {
        let p = pixel(x, y)
        var alpha = reference < 40 ? 0 : (p.1 - bg.1) / reference
        if alpha < 0.06 { alpha = 0 }
        if alpha > 1 { alpha = 1 }
        let i = (y * width + x) * 4
        guard alpha > 0 else { continue }
        if alpha == 1 { glyphPixels += 1 } else { edgePixels += 1 }
        // Un-matte against the row's background: p = a*f + (1-a)*bg.
        func straight(_ value: Double, _ back: Double) -> Double {
            min(255, max(0, (value - (1 - alpha) * back) / alpha))
        }
        let f = (straight(p.0, bg.0), straight(p.1, bg.1), straight(p.2, bg.2))
        dark[i] = UInt8(f.0.rounded()); dark[i + 1] = UInt8(f.1.rounded()); dark[i + 2] = UInt8(f.2.rounded())
        dark[i + 3] = UInt8((alpha * 255).rounded())
        // Tinted: the system colours a grey image by its luminance, so the
        // glyph keeps its vertical gradient as shades of light grey.
        let luminance = 0.2126 * f.0 + 0.7152 * f.1 + 0.0722 * f.2
        let grey = UInt8(min(255, max(0, luminance)).rounded())
        tinted[i] = grey; tinted[i + 1] = grey; tinted[i + 2] = grey
        tinted[i + 3] = UInt8((alpha * 255).rounded())
    }
}

/// A straight-alpha CGImage over the bytes; a bitmap context can't hold
/// unpremultiplied alpha, but an image over a data provider can, and PNG
/// stores it as is.
func cgImage(from pixels: [UInt8]) -> CGImage {
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}
func write(_ pixels: [UInt8], to path: String) {
    let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, cgImage(from: pixels), nil)
    guard CGImageDestinationFinalize(destination) else { FileHandle.standardError.write(Data("can't write \(path)\n".utf8)); exit(1) }
}
write(dark, to: args[2])
write(tinted, to: args[3])

// A preview of the three appearances as the Home Screen would draw them:
// light as is, dark on the system's near-black gradient, tinted with a
// blue tint over the same background. Three 512-point tiles with rounded
// corners on a mid-grey canvas.
let tile = 512, gap = 40
let canvasWidth = tile * 3 + gap * 4, canvasHeight = tile + gap * 2
let canvas = CGContext(data: nil, width: canvasWidth, height: canvasHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
canvas.setFillColor(CGColor(srgbRed: 0.55, green: 0.56, blue: 0.58, alpha: 1))
canvas.fill(CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))
func drawTile(index: Int, _ body: (CGContext, CGRect) -> Void) {
    let rect = CGRect(x: gap + index * (tile + gap), y: gap, width: tile, height: tile)
    canvas.saveGState()
    canvas.addPath(CGPath(roundedRect: rect, cornerWidth: Double(tile) * 0.2237, cornerHeight: Double(tile) * 0.2237, transform: nil))
    canvas.clip()
    body(canvas, rect)
    canvas.restoreGState()
}
drawTile(index: 0) { context, rect in context.draw(image, in: rect) }
let darkGradient = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 1), CGColor(srgbRed: 0.05, green: 0.05, blue: 0.06, alpha: 1)] as CFArray, locations: [0, 1])!
drawTile(index: 1) { context, rect in
    context.drawLinearGradient(darkGradient, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
    context.draw(cgImage(from: dark), in: rect)
}
drawTile(index: 2) { context, rect in
    context.drawLinearGradient(darkGradient, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
    // The tint is multiplied over the grey glyph, as the system does.
    context.saveGState()
    context.clip(to: rect, mask: cgImage(from: tinted))
    context.setFillColor(CGColor(srgbRed: 0.35, green: 0.62, blue: 1.0, alpha: 1))
    context.fill(rect)
    context.restoreGState()
    context.setBlendMode(.multiply)
    context.draw(cgImage(from: tinted), in: rect)
}
let preview = canvas.makeImage()!
let previewDestination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[4]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(previewDestination, preview, nil)
CGImageDestinationFinalize(previewDestination)
print("glyph \(glyphPixels) px, edge \(edgePixels) px")
