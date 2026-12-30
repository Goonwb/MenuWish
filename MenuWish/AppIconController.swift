import AppKit

/// The running app and Finder have separate icons. Never replace a signed resource.
@MainActor
final class AppIconController {
    private let bundle: Bundle
    private let defaults: UserDefaults
    private let tahoe: Bool
    private var images: [AppIconVariant: NSImage] = [:]
    private var previews: [AppIconVariant: NSImage] = [:]
    private(set) var needsRetry = false

    init(bundle: Bundle = .main, defaults: UserDefaults = .standard) {
        self.bundle = bundle
        self.defaults = defaults
        if #available(macOS 26, *) { tahoe = true } else { tahoe = false }
    }

    // One pair per distinct bitmap. Each pair is a lossless WebP base and a
    // byte-wise difference. The two 32px canvases have different optical margins.
    static func loadIcon(at url: URL, tahoe: Bool, preview: Bool = false) -> NSImage? {
        let sizes = [(1024, [512]), (512, [512, 256]), (256, [256, 128]), (128, [128]),
                     (64, [32]), (32, [16]), (32, [32]), (16, [16])]
        guard let data = try? Data(contentsOf: url),
              let pairs = try? PropertyListDecoder().decode([[Data]].self, from: data),
              pairs.count == sizes.count else { return nil }
        let icon = NSImage(size: NSSize(width: 512, height: 512))
        for ((pixels, points), pair) in zip(sizes, pairs) {
            if preview && !(64...256).contains(pixels) { continue }
            guard pair.count == 2, let bitmap = decode(pair, pixels: pixels, tahoe: tahoe) else { return nil }
            for size in points {
                let rep = NSBitmapImageRep(cgImage: bitmap)
                rep.size = NSSize(width: size, height: size)
                icon.addRepresentation(rep)
            }
        }
        return icon
    }

    private static func decode(_ pair: [Data], pixels: Int, tahoe: Bool) -> CGImage? {
        func image(_ bytes: Data) -> CGImage? {
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let cg = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  cg.width == pixels, cg.height == pixels, cg.bitsPerComponent == 8,
                  cg.bitsPerPixel == 32, cg.alphaInfo == .last, cg.bytesPerRow == pixels * 4
            else { return nil }
            return cg
        }
        guard let base = image(pair[0]) else { return nil }
        guard tahoe else { return base }
        guard let colorSpace = base.colorSpace,
              let a = base.dataProvider?.data, let b = image(pair[1])?.dataProvider?.data,
              CFDataGetLength(a) == pixels * pixels * 4, CFDataGetLength(b) == CFDataGetLength(a)
        else { return nil }
        // Undo the -1 bias used to keep unchanged alpha opaque in the delta.
        var result = [UInt8](a as Data)
        let delta = [UInt8](b as Data)
        for i in result.indices { result[i] = result[i] &+ delta[i] &+ 1 }
        guard let provider = CGDataProvider(data: Data(result) as CFData) else { return nil }
        return CGImage(width: pixels, height: pixels, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: pixels * 4, space: colorSpace,
                       bitmapInfo: base.bitmapInfo, provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    func image(for variant: AppIconVariant, preview: Bool = false) -> NSImage {
        if let image = images[variant] { return image }
        if preview, let image = previews[variant] { return image }
        if let url = bundle.url(forResource: variant.resourceName, withExtension: "bin", subdirectory: "AppIcons"),
           let image = Self.loadIcon(at: url, tahoe: tahoe, preview: preview) {
            if preview {
                previews[variant] = image
            } else {
                images[variant] = image
                previews[variant] = nil
            }
            return image
        }
        return bundle.image(forResource: "AppIcon2026Corners") ?? NSApp.applicationIconImage
    }

    @discardableResult
    func apply(_ variant: AppIconVariant, userInitiated: Bool = false) -> NSImage {
        let icon = image(for: variant)
        needsRetry = !syncFinderIcon(variant, userInitiated: userInitiated)
        // On a live reset the Dock may still have the previous Finder icon cached.
        NSApp.applicationIconImage = variant == .classic && !userInitiated && !needsRetry ? nil : icon
        return icon
    }

    private func syncFinderIcon(_ variant: AppIconVariant, userInitiated: Bool) -> Bool {
        let app = bundle.bundleURL
        // Xcode products must remain clean inputs for signing and distribution.
        guard app.pathExtension == "app", !app.path.contains("/Build/Products/") else { return false }
        let custom = app.appendingPathComponent("Icon\r")
        let key = "MenuWish.finderIcon"
        let selection = variant.rawValue + (tahoe ? "-26" : "-15")
        let manager = FileManager.default
        func modificationDate() -> Date? {
            (try? manager.attributesOfItem(atPath: custom.path))?[.modificationDate] as? Date
        }
        if let date = modificationDate() {
            // Leave icons set outside MenuWish alone until the user explicitly selects one.
            let previous = defaults.dictionary(forKey: key)
            if !userInitiated, previous?["date"] as? Date != date { return false }
            if !userInitiated, previous?["id"] as? String == selection { return true }
        } else if variant == .classic {
            return true
        }

        let image = images[variant]
        guard variant == .classic || image != nil, manager.isWritableFile(atPath: app.path),
              NSWorkspace.shared.setIcon(variant == .classic ? nil : image, forFile: app.path, options: []) else {
            return false
        }
        if let date = modificationDate(), variant != .classic {
            defaults.set(["id": selection, "date": date], forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
        NSWorkspace.shared.noteFileSystemChanged(app.path)
        return true
    }
}
