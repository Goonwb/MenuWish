import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Run from the project root with Xcode 26. This is an offline export, never an app build phase.
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let masters = root.appendingPathComponent("Design/AppIconVariants")
let resources = root.appendingPathComponent("MenuWish/Resources/AppIcons")
let classicDocument = root.appendingPathComponent("MenuWish/AppIcon2026Corners.icon")
let files = FileManager.default
let temporary = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let variants = ["A3", "A4", "C1", "C5", "F1", "F2", "F4"]
let developer = ProcessInfo.processInfo.environment["DEVELOPER_DIR"] ?? "/Applications/Xcode.app/Contents/Developer"
let composer = URL(fileURLWithPath: developer).deletingLastPathComponent()
    .appendingPathComponent("Applications/Icon Composer.app/Contents/Executables/ictool")

func run(_ tool: URL, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = tool
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    if process.terminationStatus != 0 {
        throw NSError(domain: tool.lastPathComponent, code: Int(process.terminationStatus),
                      userInfo: [NSLocalizedDescriptionKey: "Failed to export \(arguments.joined(separator: " "))"])
    }
}

func read(_ url: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width == image.height, image.width >= 1024 else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url])
    }
    return image
}

func write(_ image: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url]) }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url])
    }
}

func bitmap(_ size: Int, draw: (CGContext) -> Void) throws -> CGImage {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw CocoaError(.fileWriteUnknown) }
    context.interpolationQuality = .high
    draw(context)
    guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    return image
}

// Icon Composer exports an edge-to-edge display image. Preserve its alpha, lighting and
// enclosure. The dynamic Dock tile still needs the transparent margin used by AppKit.
func renderTahoe(_ image: CGImage, name: String) throws -> CGImage {
    let document = temporary.appendingPathComponent(name + ".icon")
    let assets = document.appendingPathComponent("Assets")
    try files.createDirectory(at: assets, withIntermediateDirectories: true)
    let layer = try bitmap(1024) { $0.draw(image, in: CGRect(x: 0, y: 0, width: 1024, height: 1024)) }
    try write(layer, to: assets.appendingPathComponent("Artwork.png"))
    let json = """
    {
      "fill": { "solid": "srgb:0.50000,0.50000,0.50000,1.00000" },
      "groups": [{
        "layers": [{ "name": "Artwork", "image-name": "Artwork.png", "glass": false }],
        "shadow": { "kind": "neutral", "opacity": 0.0 },
        "translucency": { "enabled": false, "value": 0.5 }
      }],
      "supported-platforms": { "squares": "shared", "circles": ["watchOS"] }
    }
    """
    try Data(json.utf8).write(to: document.appendingPathComponent("icon.json"))
    return try renderDocument(document)
}

func renderDocument(_ document: URL) throws -> CGImage {
    let png = temporary.appendingPathComponent(document.deletingPathExtension().lastPathComponent + ".png")
    try run(composer, [document.path, "--export-image", "--output-file", png.path, "--platform", "macOS",
                       "--rendition", "Default", "--width", "1024", "--height", "1024", "--scale", "1"])
    return try read(png)
}

// Classic Emerald already includes padding in its original PNG. Use the same framing as
// the Xcode document before applying Sequoia's mask, so the margin is added only once.
func classicArtwork() throws -> CGImage {
    struct Document: Decodable {
        struct Group: Decodable {
            struct Layer: Decodable {
                struct Position: Decodable {
                    let scale: CGFloat
                    let translation: [CGFloat]
                    enum CodingKeys: String, CodingKey {
                        case scale, translation = "translation-in-points"
                    }
                }
                let position: Position
                let image: String
                enum CodingKeys: String, CodingKey {
                    case position, image = "image-name"
                }
            }
            let layers: [Layer]
        }
        let groups: [Group]
    }
    let json = try Data(contentsOf: classicDocument.appendingPathComponent("icon.json"))
    let document = try JSONDecoder().decode(Document.self, from: json)
    guard document.groups.count == 1, document.groups[0].layers.count == 1,
          let layer = document.groups.first?.layers.first, layer.position.translation.count == 2
    else { throw CocoaError(.fileReadCorruptFile) }
    let image = try read(classicDocument.appendingPathComponent("Assets/" + layer.image))
    let side = 1024 * layer.position.scale
    let origin = (1024 - side) / 2
    let offset = layer.position.translation
    return try bitmap(1024) {
        $0.draw(image, in: CGRect(x: origin + offset[0], y: origin - offset[1], width: side, height: side))
    }
}

// One smooth cubic at each corner, fitted to the Sequoia rounded-square silhouette.
// The visible body starts ~14 px in from the diagonal of a 206 px tile.
func sequoiaMask(in rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    let r = rect.width * 0.28
    let d = r * 0.31
    let (x, y, X, Y) = (rect.minX, rect.minY, rect.maxX, rect.maxY)
    path.move(to: CGPoint(x: x + r, y: y))
    path.addLine(to: CGPoint(x: X - r, y: y))
    path.addCurve(to: CGPoint(x: X, y: y + r), control1: CGPoint(x: X - d, y: y), control2: CGPoint(x: X, y: y + d))
    path.addLine(to: CGPoint(x: X, y: Y - r))
    path.addCurve(to: CGPoint(x: X - r, y: Y), control1: CGPoint(x: X, y: Y - d), control2: CGPoint(x: X - d, y: Y))
    path.addLine(to: CGPoint(x: x + r, y: Y))
    path.addCurve(to: CGPoint(x: x, y: Y - r), control1: CGPoint(x: x + d, y: Y), control2: CGPoint(x: x, y: Y - d))
    path.addLine(to: CGPoint(x: x, y: y + r))
    path.addCurve(to: CGPoint(x: x + r, y: y), control1: CGPoint(x: x, y: y + d), control2: CGPoint(x: x + d, y: y))
    path.closeSubpath()
    return path
}

// Pixel-align each representation. The 16 pt artwork is intentionally a little larger
// on its canvas, matching the small-system-icon grid on Sequoia.
func tile(_ art: CGImage, points: Int, scale: Int, tahoe: Bool) throws -> CGImage {
    let size = points * scale
    let body: Int
    switch (points, scale) {
    case (16, _): body = 14 * scale
    case (32, _): body = 26 * scale
    case (128, 1): body = 104
    default: body = size * 824 / 1024
    }
    let margin = (size - body) / 2
    let rect = CGRect(x: margin, y: margin, width: body, height: body)
    return try bitmap(size) { context in
        let ratio = CGFloat(size) / 1024
        context.setShadow(offset: CGSize(width: 0, height: -12 * ratio), blur: 22 * ratio,
                          color: CGColor(gray: 0, alpha: 0.24))
        if !tahoe {
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.addPath(sequoiaMask(in: rect))
            context.clip()
        }
        context.draw(art, in: rect)
        if !tahoe { context.endTransparencyLayer() }
    }
}

// Compare decoded sRGB pixels, including alpha, before publishing any regenerated icons.
func verifyLossless(_ original: Data, _ compact: Data) throws {
    guard let before = CGImageSourceCreateWithData(original as CFData, nil),
          let after = CGImageSourceCreateWithData(compact as CFData, nil),
          CGImageSourceGetCount(before) == 10, CGImageSourceGetCount(after) == 10
    else { throw CocoaError(.fileReadCorruptFile) }
    func pixels(_ source: CGImageSource, _ index: Int) throws -> Data {
        guard let image = CGImageSourceCreateImageAtIndex(source, index, nil), image.width == image.height
        else { throw CocoaError(.fileReadCorruptFile) }
        let rendered = try bitmap(image.width) {
            $0.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        guard let data = rendered.dataProvider?.data else { throw CocoaError(.fileReadCorruptFile) }
        return data as Data
    }
    for index in 0..<10 {
        guard try pixels(before, index) == pixels(after, index) else {
            throw NSError(domain: "MenuWish", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "ICNS pixels changed at index \(index)"])
        }
    }
}

// Keep iconutil's small, optically aligned representations. Store only the 256–1024 px
// entries as lossless JPEG 2000 inside the same ICNS container.
func compactIcon(_ icon: Data) throws -> Data {
    func length(_ size: Int) -> Data {
        withUnsafeBytes(of: UInt32(size).bigEndian) { Data($0) }
    }
    guard icon.count >= 8, icon.starts(with: "icns".utf8) else { throw CocoaError(.fileReadCorruptFile) }
    var result = icon.prefix(8)
    var offset = 8
    while offset < icon.count {
        guard offset + 8 <= icon.count else { throw CocoaError(.fileReadCorruptFile) }
        let type = icon[offset..<(offset + 4)]
        let size = icon[(offset + 4)..<(offset + 8)].reduce(0) { $0 * 256 + Int($1) }
        guard size >= 8, offset + size <= icon.count else { throw CocoaError(.fileReadCorruptFile) }
        let id = String(decoding: type, as: UTF8.self)
        if ["ic08", "ic09", "ic10", "ic13", "ic14"].contains(id) {
            let payload = icon[(offset + 8)..<(offset + size)]
            let packed = NSMutableData()
            guard let source = CGImageSourceCreateWithData(payload as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let dest = CGImageDestinationCreateWithData(packed, "public.jpeg-2000" as CFString, 1, nil)
            else { throw CocoaError(.fileReadCorruptFile) }
            CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
            result.append(type)
            result.append(length(packed.length + 8))
            result.append(packed as Data)
        } else if id != "TOC " { // The optional table of contents would reference the old sizes.
            result.append(icon[offset..<(offset + size)])
        }
        offset += size
    }
    result.replaceSubrange(4..<8, with: length(result.count))
    try verifyLossless(icon, result)
    return result
}

func export(_ art: CGImage, name: String, tahoe: Bool) throws -> URL {
    let folder = temporary.appendingPathComponent(tahoe ? "Tahoe" : "Sequoia")
    let set = folder.appendingPathComponent(name + ".iconset")
    try files.createDirectory(at: set, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        for scale in 1...2 {
            let suffix = scale == 2 ? "@2x" : ""
            let png = set.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
            try write(tile(art, points: points, scale: scale, tahoe: tahoe), to: png)
        }
    }
    let file = folder.appendingPathComponent(name + ".icns")
    try run(URL(fileURLWithPath: "/usr/bin/iconutil"), ["-c", "icns", set.path, "-o", file.path])
    try compactIcon(Data(contentsOf: file)).write(to: file, options: .atomic)
    return file
}

try files.createDirectory(at: temporary, withIntermediateDirectories: true)
defer { try? files.removeItem(at: temporary) }
var outputs = [
    try export(classicArtwork(), name: "icon-classic", tahoe: false),
    try export(renderDocument(classicDocument), name: "icon-classic", tahoe: true)
]
for id in variants {
    let name = "icon-" + id
    let source = try read(masters.appendingPathComponent(name + ".png"))
    outputs.append(try export(source, name: name, tahoe: false))
    outputs.append(try export(renderTahoe(source, name: name), name: name, tahoe: true))
}
// Publish only after both styles and all icon sizes have rendered successfully.
for file in outputs {
    let folder = resources.appendingPathComponent(file.deletingLastPathComponent().lastPathComponent)
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(contentsOf: file).write(to: folder.appendingPathComponent(file.lastPathComponent), options: .atomic)
}
print("Exported \(outputs.count) ICNS files for Sequoia and Tahoe.")
