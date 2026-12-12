import AppKit

/// The running app and Finder have separate icons. Never replace a signed resource.
@MainActor
final class AppIconController {
    private let bundle: Bundle
    private let defaults: UserDefaults
    private let tahoe: Bool
    private var images: [AppIconVariant: NSImage] = [:]
    private(set) var needsRetry = false

    init(bundle: Bundle = .main, defaults: UserDefaults = .standard) {
        self.bundle = bundle
        self.defaults = defaults
        if #available(macOS 26, *) { tahoe = true } else { tahoe = false }
    }

    static func loadIcon(at url: URL) -> NSImage? {
        guard let image = NSImage(contentsOf: url), image.isValid else { return nil }
        // ImageIO can report lossless JPEG 2000 entries as 1×. The 256 and 512 px
        // pairs are pixel-identical, so keep one at 1× and restore the other's 2× size.
        let reps = image.representations
        for pixels in [256, 512, 1024] {
            let matches = reps.filter { $0.pixelsWide == pixels }
            guard let retina = matches.first else { return nil }
            if matches.allSatisfy({ $0.size.width == CGFloat(pixels) }) {
                retina.size = NSSize(width: pixels / 2, height: pixels / 2)
            }
        }
        image.size = NSSize(width: 512, height: 512)
        return image
    }

    func image(for variant: AppIconVariant) -> NSImage {
        if let image = images[variant] { return image }
        for directory in variant.resourceDirectories(tahoe: tahoe) {
            guard let url = bundle.url(forResource: variant.resourceName, withExtension: "icns", subdirectory: directory),
                  let image = Self.loadIcon(at: url) else { continue }
            images[variant] = image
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
