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

    // 16 pt @2x and 32 pt @1x have different optical margins on the same 32 px canvas.
    static func loadIcon(at url: URL, tahoe: Bool, preview: Bool = false,
                         reusing cachedPreview: NSImage? = nil) -> NSImage? {
        let sizes = [(1024, [512]), (512, [512, 256]), (256, [256, 128]), (128, [128]),
                     (64, [32]), (32, [16]), (32, [32]), (16, [16])]
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let pairs = try? PropertyListDecoder().decode([[Data]].self, from: data),
              pairs.count == sizes.count else { return nil }
        let icon = NSImage(size: NSSize(width: 512, height: 512))
        for ((pixels, points), pair) in zip(sizes, pairs) {
            let previewSize = (64...256).contains(pixels)
            if preview && !previewSize { continue }
            // The settings view still owns the preview. Share its bitmaps without mutating it.
            if previewSize, let cachedPreview {
                let reps = cachedPreview.representations.filter { $0.pixelsWide == pixels }
                if reps.count == points.count {
                    icon.addRepresentations(reps)
                    continue
                }
            }
            guard pair.count == 2,
                  let source = CGImageSourceCreateWithData(pair[tahoe ? 1 : 0] as CFData, nil),
                  let bitmap = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  bitmap.width == pixels, bitmap.height == pixels else { return nil }
            for size in points {
                let rep = NSBitmapImageRep(cgImage: bitmap)
                rep.size = NSSize(width: size, height: size)
                icon.addRepresentation(rep)
            }
        }
        return icon
    }

    func image(for variant: AppIconVariant, preview: Bool = false) -> NSImage {
        if let image = images[variant] { return image }
        // The catalog contains both the native icon stack and the classic green sizes.
        if variant == .green {
            let image: NSImage = bundle.image(forResource: "AppIcon2026Corners") ?? NSApp.applicationIconImage
            images[variant] = image
            return image
        }
        if preview, let image = previews[variant] { return image }
        if let url = bundle.url(forResource: variant.resourceName, withExtension: "bin", subdirectory: "AppIcons"),
           let image = Self.loadIcon(at: url, tahoe: tahoe, preview: preview, reusing: previews[variant]) {
            if preview {
                previews[variant] = image
            } else {
                images[variant] = image
                previews[variant] = nil
            }
            return image
        }
        return image(for: .green)
    }

    @discardableResult
    func apply(_ variant: AppIconVariant, userInitiated: Bool = false) -> NSImage {
        let icon = image(for: variant)
        needsRetry = !syncFinderIcon(variant, userInitiated: userInitiated)
        // Restore system rendering on 26+. Older Docks may cache the previous Finder icon on a live reset.
        let restoreDefault = variant == .green && !needsRetry && (tahoe || !userInitiated)
        NSApp.applicationIconImage = restoreDefault ? nil : icon
        return icon
    }

    private func syncFinderIcon(_ variant: AppIconVariant, userInitiated: Bool) -> Bool {
        let app = bundle.bundleURL
        guard app.pathExtension == "app" else { return false }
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
        } else if variant == .green {
            return true
        }

        // Xcode products must remain clean inputs for signing and distribution.
        guard !app.path.contains("/Build/Products/") else { return false }
        let image = images[variant]
        guard variant == .green || image != nil, manager.isWritableFile(atPath: app.path),
              NSWorkspace.shared.setIcon(variant == .green ? nil : image, forFile: app.path, options: []) else {
            return false
        }
        if let date = modificationDate(), variant != .green {
            defaults.set(["id": selection, "date": date], forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
        NSWorkspace.shared.noteFileSystemChanged(app.path)
        return true
    }
}
