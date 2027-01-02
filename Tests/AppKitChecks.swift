import AppKit
import CryptoKit

@main
struct AppKitChecks {
    static func require(_ value: @autoclosure () -> Bool, _ message: String) {
        precondition(value(), message)
    }

    @MainActor static func checkAppIcons(resources: URL) throws {
        func bitmap(at url: URL) -> NSBitmapImageRep? {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return NSBitmapImageRep(data: data)
        }
        let project = resources.deletingLastPathComponent()
        let catalog = project.appendingPathComponent("Assets.xcassets/AppIcon2026Corners.appiconset")
        struct Catalog: Decodable {
            let images: [[String: String]]
        }
        let manifest = try Data(contentsOf: catalog.appendingPathComponent("Contents.json"))
        let slots = try JSONDecoder().decode(Catalog.self, from: manifest).images
        require(slots.count == 10, "Expected ten macOS icon slots")
        require(Set(slots.compactMap { $0["filename"] }).count == 8, "Expected eight distinct default tiles")
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let slot = slots.first {
                    $0["idiom"] == "mac" && $0["size"] == "\(points)x\(points)" && $0["scale"] == "\(scale)x"
                }
                guard let file = slot?["filename"] else { fatalError("Missing \(points)pt @\(scale)x icon") }
                let url = catalog.appendingPathComponent(file)
                guard let bitmap = bitmap(at: url),
                      bitmap.pixelsWide == points * scale, bitmap.pixelsHigh == points * scale,
                      bitmap.hasAlpha else { fatalError("Missing default icon size: \(url.path)") }
            }
        }
        let layers = project.appendingPathComponent("AppIcon2026Corners.icon/Assets")
        let mouse = bitmap(at: layers.appendingPathComponent("Mouse.png"))
        require(mouse?.pixelsWide == 1024 && mouse?.pixelsHigh == 1024 && mouse?.hasAlpha == true,
                "Missing full-size mouse layer")
        require(NSImage(contentsOf: layers.appendingPathComponent("Background.svg")) != nil,
                "Unreadable vector background")
        let appIcons = resources.appendingPathComponent("AppIcons")
        let colors = AppIconVariant.allCases.filter { $0 != .green }
        let names = Set(colors.map { $0.resourceName + ".bin" })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: appIcons.path)) ?? []
        require(Set(files.filter { !$0.hasPrefix(".") }) == names, "Missing or stale icon resources")
        // Measure the tile, not the translucent shadow. 16 pt @2x and 32 pt @1x
        // deliberately have the same canvas size but different optical margins.
        let expected = ["16/14", "32/28", "32/26", "64/52", "128/104", "256/206",
                        "256/206", "512/412", "512/412", "1024/824"].sorted()
        let expectedReps = [16, 32, 128, 256, 512].flatMap { points in
            ["\(points)pt/\(points)px", "\(points)pt/\(2 * points)px"]
        }.sorted()
        // Approved RGBA bytes in variant, OS, point-size and scale order.
        var digest = SHA256()
        for variant in colors.sorted(by: { $0.rawValue < $1.rawValue }) {
            for tahoe in [false, true] {
                let url = appIcons.appendingPathComponent(variant.resourceName + ".bin")
                guard let image = AppIconController.loadIcon(at: url, tahoe: tahoe),
                      let preview = AppIconController.loadIcon(at: url, tahoe: tahoe, preview: true),
                      let selected = AppIconController.loadIcon(at: url, tahoe: tahoe, reusing: preview) else {
                    fatalError("Unreadable icon: \(url.path)")
                }
                require(preview.representations.map(\.pixelsWide).sorted() == [64, 128, 256, 256],
                        "Unexpected preview sizes for \(url.path)")
                require(selected.representations.count == image.representations.count, "Incomplete selected icon")
                let reps = image.representations.map { "\(Int($0.size.width))pt/\($0.pixelsWide)px" }.sorted()
                require(image.size == NSSize(width: 512, height: 512) && reps == expectedReps,
                        "Wrong 1× or 2× point sizes in \(url.path): \(reps)")
                var sizes: [String] = []
                let ordered = image.representations.sorted { ($0.size.width, $0.pixelsWide) < ($1.size.width, $1.pixelsWide) }
                for (index, rep) in ordered.enumerated() {
                    guard let icon = rep.cgImage(forProposedRect: nil, context: nil, hints: nil),
                          icon.width == icon.height, let bytes = icon.dataProvider?.data,
                          let context = CGContext(data: nil, width: icon.width, height: icon.height,
                                                 bitsPerComponent: 8, bytesPerRow: icon.width * 4,
                                                 space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                                            CGImageAlphaInfo.premultipliedLast.rawValue) else {
                        fatalError("Invalid representation \(index) of \(url.lastPathComponent)")
                    }
                    digest.update(data: bytes as Data)
                    let selectedRep = selected.representations.first { $0.size == rep.size && $0.pixelsWide == rep.pixelsWide }
                    let bitmap = selectedRep?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                    require(bitmap?.dataProvider?.data as Data? == bytes as Data,
                            "Selected icon differs from cold load at \(rep.size.width) pt / \(rep.pixelsWide) px")
                    let size = icon.width
                    context.draw(icon, in: CGRect(x: 0, y: 0, width: size, height: size))
                    let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
                    func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[4 * (y * size + x) + 3] }
                    let xs = (0..<size).filter { alpha($0, size / 2) >= 128 }
                    let ys = (0..<size).filter { alpha(size / 2, $0) >= 128 }
                    require(xs == ys && xs.first == (size - xs.count) / 2 && alpha(0, 0) == 0,
                            "Missing alpha or off-center \(size) px representation of \(url.path)")
                    sizes.append("\(size)/\(xs.count)")
                }
                require(sizes.sorted() == expected, "Wrong canvas/body sizes in \(url.path): \(sizes)")
            }
        }
        let actual = digest.finalize().map { String(format: "%02x", $0) }.joined()
        require(actual == "9cf8a0d31fabd226e60496c7d4014114887cb03aa5c19643d2d12be773fc26c0",
                "Decoded icon pixels changed: \(actual)")
        print("PASS: default icon layers, 10 legacy sizes and 80 pixel-verified color representations")
    }

    @MainActor static func checkFinderIcon(resources: URL) throws {
        let fm = FileManager.default
        let id = "MenuWishTests.\(UUID().uuidString)"
        let root = fm.temporaryDirectory.appendingPathComponent(id)
        let app = root.appendingPathComponent("Test.app")
        let contents = app.appendingPathComponent("Contents")
        let folder = contents.appendingPathComponent("Resources/AppIcons")
        let defaults = UserDefaults(suiteName: id)!
        defer {
            defaults.removePersistentDomain(forName: id)
            try? fm.removeItem(at: root)
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"]
        try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
        for variant in [AppIconVariant.orange, .pink] {
            let name = variant.resourceName + ".bin"
            try fm.copyItem(at: resources.appendingPathComponent("AppIcons/" + name),
                            to: folder.appendingPathComponent(name))
        }
        let bundle = Bundle(url: app)!
        let file = app.appendingPathComponent("Icon\r")
        let initial = AppIconController(bundle: bundle, defaults: defaults)
        let preview = initial.image(for: .orange, preview: true)
        require(initial.image(for: .orange, preview: true) === preview, "Preview was decoded twice")
        let full = initial.apply(.orange, userInitiated: true)
        require(full !== preview && full.representations.count == 10, "Preview used for Finder")
        require(preview.representations.allSatisfy { rep in full.representations.contains { $0 === rep } },
                "Selecting a color decoded its preview bitmaps again")
        require(initial.image(for: .orange, preview: true) === full, "Full image did not replace preview")
        require(!initial.needsRetry && fm.fileExists(atPath: file.path), "Failed to install a custom icon")
        let attributes = try fm.attributesOfItem(atPath: file.path)
        let relaunched = AppIconController(bundle: bundle, defaults: defaults)
        relaunched.apply(.orange)
        let afterLaunch = try fm.attributesOfItem(atPath: file.path)
        require(!relaunched.needsRetry && attributes[.modificationDate] as? Date == afterLaunch[.modificationDate] as? Date,
                "Unchanged icon was rewritten on relaunch")
        relaunched.apply(.pink, userInitiated: true)
        require(!relaunched.needsRetry, "Could not switch alternate icons")
        relaunched.apply(.green, userInitiated: true)
        require(!relaunched.needsRetry && !fm.fileExists(atPath: file.path), "Could not restore the system default")
        relaunched.apply(.orange)
        require(!relaunched.needsRetry && fm.fileExists(atPath: file.path), "Missing icon was not reapplied")
        try fm.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: file.path)
        relaunched.apply(.green)
        require(relaunched.needsRetry && fm.fileExists(atPath: file.path), "External icon was removed on launch")
        relaunched.apply(.green, userInitiated: true)
        require(!relaunched.needsRetry && !fm.fileExists(atPath: file.path), "Explicit reset failed")
        print("PASS: Finder icon switch, relaunch, replacement, external edit and reset")
    }

    @MainActor static func checkHeatmap() {
        let calendar = Calendar(identifier: .gregorian)
        for shift in 0..<7 {
            let date = calendar.date(byAdding: .day, value: shift, to: Date())!
            let window = UsageActivity(endingAt: date)
            let counts = [window.key(window.start): 2, window.key(date): 8]
            let days = window.days(counts)
            require(days.count == 365 && days.first?.count == 2 && days.last?.count == 8,
                    "Wrong endpoints in the rolling year")
            // Only positive counts in the visible year should suppress the wave.
            let expired = calendar.date(byAdding: .day, value: -1, to: window.start)!
            let empty = [window.key(expired): 7, window.key(date): 0]
            let view = UsageHeatmapView(activity: window, counts: empty, accent: .systemGreen, isEnglish: false)
            var hits = [Int]()
            for column in 0..<53 {
                for row in 0..<7 {
                    if let index = view.dayIndex(at: NSPoint(x: 27 + column * 9, y: 20 + row * 9)) {
                        hits.append(index)
                    }
                }
            }
            require(hits == Array(0..<365), "A date is unreachable or a blank cell is interactive")
            require(view.dayIndex(at: .zero) == nil, "Month label must not capture a date")
            let panel = NSWindow(contentRect: NSRect(origin: .zero, size: view.intrinsicContentSize),
                                 styleMask: .borderless, backing: .buffered, defer: false)
            panel.contentView = view
            view.animateEntrance(reduceMotion: true)
            require(view.layer?.sublayers?.isEmpty != false, "Reduce Motion should skip the entrance")
            view.animateEntrance(reduceMotion: false)
            let layers = view.layer?.sublayers ?? []
            require(layers.count == 2, "Expected a tile container and today's outline")
            let tiles = layers[0].sublayers ?? []
            require(!tiles.isEmpty && tiles.count < days.count, "The entrance should reuse small tiles")
            var flashes: [(day: Int, column: Int, start: Double, peak: Double, tail: Double)] = []
            for tile in tiles {
                guard let group = tile.animation(forKey: "twinkles") as? CAAnimationGroup,
                      let frames = group.animations?.compactMap({ $0 as? CAKeyframeAnimation }),
                      let positions = frames.first(where: { $0.keyPath == "position" }),
                      let points = positions.values as? [NSValue],
                      let flash = frames.first(where: { $0.keyPath == "opacity" }),
                      let times = flash.keyTimes, times.count >= 3 else {
                    fatalError("Missing tile keyframes")
                }
                require(positions.calculationMode == .discrete && tile.bounds.size == NSSize(width: 7, height: 7),
                        "Highlights must stay inside individual cells without sliding")
                require(Int(flash.repeatCount) == points.count && tile.opacity == 0,
                        "Each position needs a single flash and must end transparent")
                for (i, point) in points.enumerated() {
                    guard let day = view.dayIndex(at: point.pointValue) else { fatalError("Flash outside calendar") }
                    let start = group.beginTime + Double(i) * flash.duration
                    flashes.append((day, (day + window.firstWeekdayOffset) / 7, start,
                                    start + times[1].doubleValue * flash.duration,
                                    start + times[2].doubleValue * flash.duration))
                }
            }
            flashes.sort { $0.day < $1.day }
            require(flashes.map(\.day) == hits, "Each calendar day should light up exactly once")
            let start = flashes.map(\.start).min()!
            for (time, column) in [(0.22, 10), (0.42, 26), (0.62, 41)] {
                let bright = flashes.filter { $0.start < start + time && $0.tail > start + time }
                let columns = Set(bright.map(\.column))
                require(columns.count >= 7 && columns.allSatisfy { abs($0 - column) <= 9 },
                        "Several neighboring weeks should light together and move left to right")
                let week = flashes.filter { $0.column == column }
                require(week.map(\.peak).max()! - week.map(\.peak).min()! > 0.02,
                        "Cells in one column should not peak in lockstep")
            }
            let outline = layers[1]
            guard let pulse = outline.animation(forKey: "today") else { fatalError("Missing today marker") }
            require(view.dayIndex(at: outline.position) == days.indices.last &&
                    abs(pulse.beginTime - flashes.last!.peak) < 0.001 &&
                    pulse.beginTime - start < 0.85 && pulse.beginTime + pulse.duration - start < 1.25,
                    "The fast wave should end with today's pulse")

            let full = Dictionary(uniqueKeysWithValues: days.map { (window.key($0.date), 10) })
            for daily in [[window.key(date): 1], [window.key(window.start): 1], counts, full] {
                let chart = UsageHeatmapView(activity: window, counts: daily, accent: .systemGreen, isEnglish: true)
                panel.contentView = chart
                chart.animateEntrance(reduceMotion: true)
                require(chart.layer?.sublayers?.isEmpty != false, "Reduce Motion should also skip today's pulse")
                chart.animateEntrance(reduceMotion: false)
                let overlays = chart.layer?.sublayers ?? []
                guard overlays.count == 1, let marker = overlays.first as? CAShapeLayer, let path = marker.path,
                      let animation = marker.animation(forKey: "today") as? CAKeyframeAnimation else {
                    fatalError("A single active day must disable the whole wave")
                }
                require(chart.dayIndex(at: marker.position) == days.indices.last &&
                        marker.fillColor == nil && marker.opacity == 0 && animation.keyPath == "opacity" &&
                        animation.duration < 0.65 && marker.sublayers?.isEmpty != false,
                        "Only today's outline may pulse when there are records")
                let stroke = path.copy(strokingWithWidth: marker.lineWidth, lineCap: .butt, lineJoin: .round, miterLimit: 1)
                let corner = CGPoint(x: marker.bounds.midX - 3.5, y: marker.bounds.midY - 3.5)
                require(!stroke.contains(corner) && marker.bounds.width - marker.lineWidth >= 7 &&
                        marker.bounds.width + marker.lineWidth <= 11,
                        "Today's stroke must fit between the heatmap cells")
            }
        }
        print("PASS: 365-cell empty wave, outline-only entrance with records, all weekday offsets and reduced motion")
    }

    @MainActor static func main() throws {
        _ = NSApplication.shared
        checkHeatmap()
        if let path = CommandLine.arguments.dropFirst().first {
            let resources = URL(fileURLWithPath: path)
            try checkAppIcons(resources: resources)
            try checkFinderIcon(resources: resources)
        }
        let page = URL(string: "https://github.com/Goonwb/MenuWish/releases/tag/v0.1.3")!
        let markdown = "Introduction\r\n\r\n\r\n## Changes\r\n\r\n\r\n- **分类与排序**：中文与 emoji 🎉\r\n- [Release page](https://github.com/Goonwb/MenuWish/releases)\r\n\r\n---\r\n\r\n## 更新内容\r\n- 中文说明"
        let short = ReleaseNotesView(release: ReleaseDetails(version: "v0.1.3", page: page, notes: markdown), isEnglish: false)
        let shortScroll = short.subviews.compactMap { $0 as? NSScrollView }.first!
        let shortText = shortScroll.documentView as! NSTextView
        require(!shortText.string.contains("\n\n"), "Source blank lines became empty visual paragraphs")
        require(!shortText.string.contains("\r"), "CRLF caused extra paragraphs")
        require(shortText.string.contains("分类与排序") && shortText.string.contains("🎉"), "Unicode release notes were damaged")
        var hasLink = false
        let content = shortText.attributedString()
        content.enumerateAttribute(.link, in: NSRange(location: 0, length: content.length)) { value, _, _ in
            if value != nil { hasLink = true }
        }
        require(hasLink, "The release page link was lost")
        require(shortText.string.contains("Release page\n\u{FFFC}\n更新内容"),
            "The bilingual divider was lost or rendered as literal Markdown")
        let headingIndex = (content.string as NSString).range(of: "更新内容").location
        let headingFont = content.attribute(.font, at: headingIndex, effectiveRange: nil) as! NSFont
        let bodyFont = content.attribute(.font, at: 0, effectiveRange: nil) as! NSFont
        require(headingFont.pointSize > bodyFont.pointSize, "Headings are indistinguishable from body text")

        let rules = ReleaseNotesView(release: ReleaseDetails(version: "v1.0", page: page,
            notes: "---\n***\n___\n- - -\n*\t*\t*\n_ _ _\n- Ordinary list\n**Bold text**"), isEnglish: false)
        let rulesText = rules.subviews.compactMap { $0 as? NSScrollView }.first!.documentView as! NSTextView
        var ruleCount = 0
        let rulesContent = rulesText.attributedString()
        rulesContent.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rulesContent.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment, let cell = attachment.attachmentCell else { return }
            ruleCount += 1
            require(cell.cellSize().width == rulesText.textContainer!.containerSize.width,
                "The divider does not match the text width")
            let glyphs = rulesText.layoutManager!.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let bounds = rulesText.layoutManager!.boundingRect(forGlyphRange: glyphs, in: rulesText.textContainer!)
            require(bounds.minX >= 0 && bounds.maxX <= rulesText.textContainer!.containerSize.width,
                "The divider extends beyond the text container")
            require(bounds.height < 20, "The divider introduced an oversized blank row")
        }
        require(ruleCount == 6, "Markdown thematic-break variants were not rendered")
        require(rulesText.string.contains("•\tOrdinary list") && rulesText.string.contains("Bold text"),
            "A list item or inline emphasis was mistaken for a divider")

        let long = ReleaseNotesView(release: ReleaseDetails(version: "v0.1.3", page: page,
            notes: Array(repeating: markdown, count: 100).joined(separator: "\n\n")), isEnglish: false)
        let scroll = long.subviews.compactMap { $0 as? NSScrollView }.first!
        let text = scroll.documentView as! NSTextView
        let height = text.frame.height
        require(height > scroll.contentSize.height, "Long notes have no scroll range")
        let start = CFAbsoluteTimeGetCurrent()
        for index in 0..<300 {
            let y = CGFloat(index % 100) / 99 * (height - scroll.contentSize.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            text.layoutManager!.ensureLayout(for: text.textContainer!)
            require(text.frame.height == height, "The document height changes during scrolling")
        }
        require(ceil(text.layoutManager!.usedRect(for: text.textContainer!).height) + 20 <= height,
            "The final paragraph is clipped")
        print("PASS: compact formatting, Unicode and links, bilingual dividers and heading hierarchy, fixed document height across 300 scroll positions (\(Int((CFAbsoluteTimeGetCurrent() - start) * 1000)) ms)")
    }
}
