// The alternate app icons from the light 1024 image: the glyph is lifted
// off its navy gradient the way make-icon-variants.swift does, then set
// on another gradient in another colour. Writes an .appiconset per theme
// and a 180 px preview .imageset per icon, the classic one included, for
// the picker in Settings.
//
//   swift Scripts/make-icon-themes.swift <light.png> <Assets.xcassets>
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write(Data("usage: make-icon-themes <light.png> <Assets.xcassets>\n".utf8))
    exit(2)
}
guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    FileHandle.standardError.write(Data("can't read \(args[1])\n".utf8))
    exit(1)
}
let assets = URL(fileURLWithPath: args[2])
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

// The glyph's coverage and its own colour per pixel, as make-icon-variants
// finds them: the row's left edge is background, the green lift says glyph.
var alphas = [Double](repeating: 0, count: width * height)
var shades = [Double](repeating: 0, count: width * height)
for y in 0..<height {
    let bg = pixel(2, y)
    let lifts = (0..<width).map { pixel($0, y).1 - bg.1 }.filter { $0 > 20 }.sorted()
    let reference = lifts.isEmpty ? 0.0 : lifts[Int(Double(lifts.count - 1) * 0.95)] * 0.8
    for x in 0..<width {
        let p = pixel(x, y)
        var alpha = reference < 40 ? 0 : (p.1 - bg.1) / reference
        if alpha < 0.06 { alpha = 0 }
        if alpha > 1 { alpha = 1 }
        guard alpha > 0 else { continue }
        func straight(_ value: Double, _ back: Double) -> Double {
            min(255, max(0, (value - (1 - alpha) * back) / alpha))
        }
        let f = (straight(p.0, bg.0), straight(p.1, bg.1), straight(p.2, bg.2))
        alphas[y * width + x] = alpha
        shades[y * width + x] = (0.2126 * f.0 + 0.7152 * f.1 + 0.0722 * f.2) / 255
    }
}
let brightest = shades.max() ?? 1

struct Theme {
    let name: String
    let top: (Double, Double, Double)
    let bottom: (Double, Double, Double)
    let glyph: (Double, Double, Double)
}
let themes = [
    Theme(name: "Mint", top: (0.18, 0.62, 0.40), bottom: (0.05, 0.30, 0.19), glyph: (1.0, 1.0, 1.0)),
    Theme(name: "Graphite", top: (0.24, 0.24, 0.26), bottom: (0.08, 0.08, 0.09), glyph: (0.92, 0.92, 0.94)),
    Theme(name: "Sunset", top: (0.62, 0.22, 0.42), bottom: (0.24, 0.10, 0.32), glyph: (1.0, 0.84, 0.42)),
]

func render(_ theme: Theme) -> [UInt8] {
    var out = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        let t = Double(y) / Double(height - 1)
        let bg = (theme.top.0 + (theme.bottom.0 - theme.top.0) * t, theme.top.1 + (theme.bottom.1 - theme.top.1) * t, theme.top.2 + (theme.bottom.2 - theme.top.2) * t)
        for x in 0..<width {
            let i = y * width + x
            let alpha = alphas[i]
            // The glyph keeps its own shading as a lift of the theme colour.
            let shade = 0.72 + 0.28 * (shades[i] / brightest)
            let glyph = (theme.glyph.0 * shade, theme.glyph.1 * shade, theme.glyph.2 * shade)
            let r = alpha * glyph.0 + (1 - alpha) * bg.0
            let g = alpha * glyph.1 + (1 - alpha) * bg.1
            let b = alpha * glyph.2 + (1 - alpha) * bg.2
            out[i * 4] = UInt8(min(255, max(0, r * 255)).rounded())
            out[i * 4 + 1] = UInt8(min(255, max(0, g * 255)).rounded())
            out[i * 4 + 2] = UInt8(min(255, max(0, b * 255)).rounded())
            out[i * 4 + 3] = 255
        }
    }
    return out
}

func cgImage(from pixels: [UInt8]) -> CGImage {
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}

func write(_ image: CGImage, to url: URL) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { FileHandle.standardError.write(Data("can't write \(url.path)\n".utf8)); exit(1) }
}

func scaled(_ image: CGImage, to size: Int) -> CGImage {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    return context.makeImage()!
}

func writeSet(at url: URL, contents: String, image: CGImage, fileName: String) {
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try! Data(contents.utf8).write(to: url.appending(path: "Contents.json"))
    write(image, to: url.appending(path: fileName))
}

func writePreview(name: String, image: CGImage) {
    let contents = """
    {
      "images" : [
        {
          "filename" : "IconPreview-\(name).png",
          "idiom" : "universal",
          "scale" : "3x"
        }
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }

    """
    writeSet(at: assets.appending(path: "IconPreview-\(name).imageset"), contents: contents, image: scaled(image, to: 180), fileName: "IconPreview-\(name).png")
}

writePreview(name: "Classic", image: image)
for theme in themes {
    let icon = cgImage(from: render(theme))
    let contents = """
    {
      "images" : [
        {
          "filename" : "AppIcon-1024.png",
          "idiom" : "universal",
          "platform" : "ios",
          "size" : "1024x1024"
        }
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }

    """
    writeSet(at: assets.appending(path: "AppIcon-\(theme.name).appiconset"), contents: contents, image: icon, fileName: "AppIcon-1024.png")
    writePreview(name: theme.name, image: icon)
    print("wrote AppIcon-\(theme.name)")
}
