import Foundation

@main
struct FeatureChecks {
    static func require(_ value: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !value() { throw NSError(domain: "FeatureChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }

    static func checkActivity(in root: URL) throws {
        let calendar = Calendar(identifier: .gregorian)
        let leapDay = calendar.date(from: DateComponents(year: 2024, month: 2, day: 29, hour: 12))!
        func day(_ delta: Int) -> Date { calendar.date(byAdding: .day, value: delta, to: leapDay)! }
        let host = root.appendingPathComponent("activity")
        let file = root.appendingPathComponent("finder.json")
        let usage = UsageMilestoneStore(appSupportDirectory: host, extensionUsageFileURL: file, backupDefaults: nil)
        var finder = try JSONDecoder().decode(FinderUsage.self, from: Data(#"{"copyPathCount":20}"#.utf8))
        try JSONEncoder().encode(finder).write(to: file)
        try require(usage.syncExtensionUsage(at: day(-1)) == 20 && usage.currentSnapshot.daily.isEmpty,
                    "Undated usage must not populate the heatmap")
        finder.recordCopy(at: day(-1))
        finder.recordCopy(at: leapDay)
        finder.recordCopy(at: leapDay)
        try JSONEncoder().encode(finder).write(to: file)
        usage.recordMainAppAction(.fileCreated, at: leapDay)
        usage.recordMainAppAction(.terminalOpened, at: day(1))
        finder.recordCopy(at: day(1))
        try JSONEncoder().encode(finder).write(to: file)
        try require(usage.syncExtensionUsage(at: day(1)) == 26 && usage.syncExtensionUsage(at: day(1)) == 26 &&
                    usage.currentSnapshot.daily == [20240228: 1, 20240229: 3, 20240301: 2],
                    "Delayed and repeated extension sync must preserve each actual day once")
        try require(usage.selectIconVariant(.retro), "The 20-use reward should be available")
        usage.syncExtensionUsage(at: day(364))
        try require(usage.currentSnapshot.daily == [20240229: 3, 20240301: 2], "Day 365 should remain visible")
        let relaunched = UsageMilestoneStore(appSupportDirectory: host, extensionUsageFileURL: file, backupDefaults: nil)
        relaunched.syncExtensionUsage(at: day(365))
        try require(relaunched.currentSnapshot.daily == [20240301: 2] && relaunched.totalActionCount == 26 &&
                    relaunched.selectedIconVariant == .retro, "Heatmap pruning changed lifetime progress")
        var full = FinderUsage()
        for offset in 0...400 { full.recordCopy(at: day(offset)) }
        let bytes = try JSONEncoder().encode(full).count
        try require(full.daily?.count == 365 && full.copyPathCount == 401 && bytes < 6000,
                    "Daily history must remain bounded independently of the lifetime counter")
        print("PASS: 365-day heatmap, leap day, cross-day sync, lifetime unlocks and bounded storage (\(bytes) bytes)")
    }

    static func main() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let templates = root.appendingPathComponent("MenuWish/Resources/Templates")
        let temporary = fm.temporaryDirectory.appendingPathComponent("MenuWish-check-\(UUID())")
        try fm.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temporary) }
        try checkActivity(in: temporary)
        let folder = temporary.appendingPathComponent("中文 folder & \"quoted\"")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for kind in NewFileKind.allCases {
            try require(MenuAction(rawValue: kind.action)?.fileKind == kind, "File action is missing from the menu")
            let first = try NewFileCreator.create(kind, in: folder, templates: templates)
            try require(first.lastPathComponent == "Untitled.\(kind.fileExtension)", "Wrong filename")
            let expected = kind.usesTemplate ? try Data(contentsOf: templates.appendingPathComponent("Blank.\(kind.fileExtension)")) : Data()
            try require(Data(contentsOf: first) == expected, "Invalid file contents")
            let sentinel = Data("Do not overwrite".utf8)
            try sentinel.write(to: first)
            let second = try NewFileCreator.create(kind, in: folder, templates: templates)
            try require(second.lastPathComponent == "Untitled 2.\(kind.fileExtension)", "Duplicate name was not numbered")
            try require(Data(contentsOf: first) == sentinel, "Existing file overwritten")
            try require(Data(contentsOf: second) == expected, "Duplicate contents incorrect")
        }
        let missing = temporary.appendingPathComponent("missing")
        do {
            _ = try NewFileCreator.create(.markdown, in: missing, templates: nil)
            throw NSError(domain: "Unexpected creation in a missing directory", code: 1)
        } catch is CocoaError {}
        for kind in NewFileKind.allCases where kind.usesTemplate {
            do {
                _ = try NewFileCreator.create(kind, in: folder, templates: missing)
                throw NSError(domain: "Missing template silently accepted", code: 1)
            } catch is CocoaError {}
        }
        // Exclusive creation must skip broken symbolic links as well as regular files.
        try fm.createSymbolicLink(atPath: folder.appendingPathComponent("Untitled 3.md").path, withDestinationPath: missing.path)
        let afterLink = try NewFileCreator.create(.markdown, in: folder, templates: nil)
        try require(afterLink.lastPathComponent == "Untitled 4.md", "Broken symlink was replaced")

        let concurrent = temporary.appendingPathComponent("concurrent")
        try fm.createDirectory(at: concurrent, withIntermediateDirectories: true)
        DispatchQueue.concurrentPerform(iterations: 20) { _ in
            do { _ = try NewFileCreator.create(.markdown, in: concurrent, templates: nil) }
            catch { fatalError("Concurrent creation failed: \(error)") }
        }
        try require(fm.contentsOfDirectory(atPath: concurrent.path).count == 20, "Concurrent files were lost")

        var layout = MenuLayout()
        try require(layout.categories == [.files, .tools], "Default categories changed")
        try require(layout.move(.tools, by: -1), "Category move failed")
        try require(layout.move(.markdown, by: -1), "Action move failed")
        try require(layout.move(.copyPath, by: -1), "Tool move failed")
        try require(!layout.move(.markdown, by: -1), "Action moved outside its category")
        try require(!layout.move(.tools, by: -1), "Category moved outside the list")
        try require(MenuLayout(serialized: layout.serialized) == layout, "Sort order did not persist")
        try require(MenuLayout(serialized: "bad data") == MenuLayout(), "Corrupt order did not recover")
        let migrated = MenuLayout(serialized: #"{"categories":["tools","tools","future"],"actions":{"files":["new-markdown","new-markdown","terminal","unknown"],"tools":["copy-path"]}}"#)
        try require(migrated.categories == [.tools, .files], "Category migration duplicated or lost a group")
        try require(migrated.orderedActions(in: .files) == [.markdown, .text, .numbers, .pages, .keynote, .word, .excel, .powerpoint], "New actions were not appended safely")
        try require(migrated.orderedActions(in: .tools) == [.copyPath, .terminal], "Tool migration failed")
        var enabled = Dictionary(uniqueKeysWithValues: MenuAction.allCases.map { ($0.preferenceKey, true) })
        try require(layout.enabledGroups(values: enabled).first == [.copyPath, .terminal], "Menu ignored category order")
        MenuCategory.tools.actions.forEach { enabled[$0.preferenceKey] = false }
        try require(layout.enabledGroups(values: enabled).count == 1, "Empty category was retained")
        MenuAction.allCases.forEach { enabled[$0.preferenceKey] = false }
        try require(layout.enabledGroups(values: enabled).isEmpty, "Disabled actions leaked into the menu")

        try require(MenuDisplayMode.resolved(nil, legacyGrouped: false) == .flat, "Legacy flat mode changed")
        try require(MenuDisplayMode.resolved("", legacyGrouped: true) == .grouped, "Legacy grouped mode changed")
        try require(MenuDisplayMode.resolved("future", legacyGrouped: true) == .grouped, "Invalid mode did not recover")
        for mode in MenuDisplayMode.allCases {
            try require(MenuDisplayMode.resolved(mode.rawValue, legacyGrouped: false) == mode, "Mode did not persist")
        }
        let allEnabled = Dictionary(uniqueKeysWithValues: MenuAction.allCases.map { ($0.preferenceKey, true) })
        let legacy = MenuLayout(serialized: #"{"unified":["copy-path","new-pages","terminal","new-keynote","new-text","new-numbers","new-markdown"]}"#)
        try require(legacy.unifiedActions == [.copyPath, .pages, .terminal, .keynote, .text, .numbers, .markdown, .word, .excel, .powerpoint], "Office upgrade changed existing action order")
        let legacyPreferences = ["isNewPagesEnabled": false, "isTerminalEnabled": false]
        for action in [MenuAction.word, .excel, .powerpoint] {
            try require(legacy.enabledActions(values: legacyPreferences).contains(action), "New Office action was not enabled by default")
            var preferences = legacyPreferences
            preferences[action.preferenceKey] = false
            for mode in MenuDisplayMode.allCases {
                try require(!legacy.menuGroups(mode: mode, values: preferences).flatMap(\.actions).contains(action), "Disabled Office action remained in menu")
            }
        }
        var categorized = MenuLayout()
        // Interleave a tool with file actions, then reorder inside a category.
        _ = categorized.moveUnified(.terminal, by: -1)
        let interleaved = categorized.unifiedActions
        try require(categorized.moveWithinCategory(.keynote, by: -1), "Category action move failed")
        try require(categorized.unifiedActions.firstIndex(of: .terminal) == interleaved.firstIndex(of: .terminal), "Category sort moved an unrelated tool")
        let globalOrder = categorized.unifiedActions
        try require(categorized.moveCategory(.tools, by: -1), "Category order move failed")
        try require(categorized.unifiedActions == globalOrder, "Category sorting overwrote flat order")
        let groups = categorized.menuGroups(mode: .categorized, values: allEnabled)
        try require(groups.map(\.category) == [.tools, .files], "Category menu order is wrong")
        try require(groups[0].actions == [.terminal, .copyPath], "Tool submenu contains wrong actions")
        try require(groups[1].actions == [.text, .markdown, .numbers, .keynote, .pages, .word, .excel, .powerpoint], "File submenu ignored item order")
        try require(groups[0].title(isEnglish: false) == "常用工具", "Category title is ambiguous")
        try require(groups[1].title(isEnglish: true) == "New Files", "English category title is wrong")
        for mode in [MenuDisplayMode.flat, .grouped] {
            let result = categorized.menuGroups(mode: mode, values: allEnabled)
            try require(result.count == 1 && result[0].category == nil && result[0].actions == globalOrder,
                        "Flat or combined mode lost global order")
        }
        var filtered = allEnabled
        MenuCategory.files.actions.forEach { filtered[$0.preferenceKey] = false }
        try require(categorized.menuGroups(mode: .categorized, values: filtered).map(\.category) == [.tools], "Empty submenu remained visible")
        for mode in MenuDisplayMode.allCases {
            try require(categorized.menuGroups(mode: mode, values: enabled).isEmpty, "All-disabled menu is not empty")
        }
        try require(MenuLayout(serialized: categorized.serialized) == categorized, "Categorized sort did not persist")
        try require(!categorized.moveWithinCategory(.text, by: -1), "Item escaped its category")
        let beforeDrag = categorized.unifiedActions
        try require(categorized.moveCategory(.files, to: 0), "Category drop at start failed")
        try require(categorized.moveCategory(.files, to: 1), "Category drop at end failed")
        try require(!categorized.moveCategory(.files, to: 1), "Drop in place changed order")
        try require(!categorized.moveCategory(.files, to: 2) && !categorized.moveCategory(.files, to: -1), "Invalid drop changed order")
        try require(categorized.unifiedActions == beforeDrag, "Dragging a category changed its contents")
        try require(MenuLayout(serialized: categorized.serialized) == categorized, "Dragged category order did not persist")


        try require(AppDisplayLocation.resolved(nil) == .menuBar, "First launch should use the menu bar")
        try require(AppDisplayLocation.resolved("obsolete") == .menuBar, "Invalid display preference hid all entry points")
        for location in AppDisplayLocation.allCases {
            try require(AppDisplayLocation.resolved(location.rawValue) == location, "Display mode did not round-trip")
            try require(location.quitsWhenLastWindowCloses == (location == .hidden), "Only hidden mode should quit on last window close")
        }
        try require(AppDisplayLocation.menuBar.showsMenuBar && !AppDisplayLocation.menuBar.showsDock, "Menu-bar-only mode is incorrect")
        try require(!AppDisplayLocation.hidden.showsMenuBar && !AppDisplayLocation.hidden.showsDock, "Hidden mode should show neither entry point")
        try require(!AppDisplayLocation.dock.showsMenuBar && AppDisplayLocation.dock.showsDock, "Dock-only mode is incorrect")
        try require(AppDisplayLocation.both.showsMenuBar && AppDisplayLocation.both.showsDock, "Both mode is incorrect")

        func release(_ version: String, _ url: String = "https://github.com/Goonwb/MenuWish/releases/tag/v1", prerelease: Bool = false, notes: String? = "## 更新\n- **新功能**\n- 修复菜单") throws -> Data {
            try JSONSerialization.data(withJSONObject: ["tag_name": version, "html_url": url, "draft": false, "prerelease": prerelease, "body": notes as Any? ?? NSNull()])
        }
        let current = "0.1.3"
        for version in ["v0.1.3", "0.1.3.0", "v0.1.2"] {
            guard case let .upToDate(details) = try UpdateChecker.result(data: release(version), statusCode: 200, currentVersion: current) else { fatalError("Incorrect latest version status") }
            try require(details.notes?.contains("新功能") == true, "Latest release notes were discarded")
        }
        for version in ["v0.1.4", "v0.1.10", "v1.0.0"] {
            guard case .available = try UpdateChecker.result(data: release(version), statusCode: 200, currentVersion: current) else { fatalError("Missed update") }
        }
        try require(UpdateChecker.result(data: Data(), statusCode: 404, currentVersion: current) == .noRelease, "404 handling")
        for status in [403, 429, 500] {
            do {
                _ = try UpdateChecker.result(data: Data(), statusCode: status, currentVersion: current)
                fatalError("HTTP error treated as success")
            } catch UpdateCheckError.httpStatus(let value) { try require(value == status, "Wrong HTTP status") }
        }
        for data in [Data("not json".utf8), try release("unknown"), try release("1..3"), try release("v0.2.0", "https://example.com/file"), try release("v0.2.0", prerelease: true)] {
            do {
                _ = try UpdateChecker.result(data: data, statusCode: 200, currentVersion: current)
                fatalError("Invalid release treated as success")
            } catch UpdateCheckError.invalidRelease {}
        }
        for notes in [nil, "", "  \n  "] as [String?] {
            guard case let .available(details) = try UpdateChecker.result(data: release("v1.0.0", notes: notes), statusCode: 200, currentVersion: current) else { fatalError("Missing notes blocked update") }
            try require(details.notes == "", "Empty notes were not normalized")
        }
        let page = URL(string: "https://github.com/Goonwb/MenuWish/releases/tag/v0.1.10")!
        try require(UpdateChecker.resultFromRedirect(url: page, statusCode: 200, currentVersion: current) == .available(ReleaseDetails(version: "v0.1.10", page: page, notes: nil)), "Rate-limit fallback failed")
        let feed = Data("""
        <feed xmlns="http://www.w3.org/2005/Atom"><entry><link href="https://example.com/wrong"/><content>Wrong release</content></entry><entry><link href="\(page.absoluteString)"/><content type="html">&lt;p&gt;English notes&lt;/p&gt;&lt;hr&gt;&lt;h3&gt;更新&lt;/h3&gt;&lt;ul&gt;&lt;li&gt;&lt;strong&gt;分类&lt;/strong&gt; &amp;amp; 排序&lt;/li&gt;&lt;/ul&gt;&lt;script&gt;ignored()&lt;/script&gt;&lt;img src="https://example.com/image"/&gt;</content></entry></feed>
        """.utf8)
        let notes = UpdateChecker.notesFromFeed(data: feed, releasePage: page)
        try require(notes?.contains("## 更新") == true && notes?.contains("- **分类** & 排序") == true, "Feed notes formatting failed")
        try require(notes?.contains("English notes\n\n---\n\n## 更新") == true, "Feed dropped the bilingual horizontal rule")
        try require(notes?.contains("ignored()") == false && notes?.contains("Wrong release") == false, "Feed included unrelated content")
        try require(UpdateChecker.notesFromFeed(data: feed, releasePage: URL(string: "https://github.com/Goonwb/MenuWish/releases/tag/v99.0")!) == nil, "Feed selected another version")
        try require(UpdateChecker.notesFromFeed(data: Data("<feed/>".utf8), releasePage: page) == nil, "Empty feed was treated as a release")
        for url in [URL(string: "https://github.com/Goonwb/MenuWish/releases/latest")!, URL(string: "https://example.com/releases/tag/v99.0")!] {
            do {
                _ = try UpdateChecker.resultFromRedirect(url: url, statusCode: 200, currentVersion: current)
                fatalError("Invalid redirect treated as a release")
            } catch UpdateCheckError.invalidRelease {}
        }

        // Usage milestones: cross-version continuity, extension reset safety, backup recovery, and one-time update banner.
        let milestoneSupport = temporary.appendingPathComponent("milestone-support", isDirectory: true)
        let extUsageFile = temporary.appendingPathComponent("ext/extension-usage.json")
        let suiteName = "com.codex.MenuWish.test.\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let storeV1 = UsageMilestoneStore(
            appSupportDirectory: milestoneSupport,
            extensionUsageFileURL: extUsageFile,
            backupDefaults: testDefaults
        )
        try require(!storeV1.handleAppLaunch(currentVersion: "1.0"), "Fresh install should not show post-update banner")
        try require(storeV1.totalActionCount == 0, "Initial milestone count should be zero")
        try require(storeV1.selectedIconVariant == .classic, "Default icon should be classic")
        try require(!storeV1.selectIconVariant(.neon), "Locked icon must not be selectable before threshold")
        try require(AppIconVariant.allCases.map(\.rawValue) == ["classic", "A3", "A4", "C1", "F1", "F4", "F2", "C5"],
                    "Unexpected app icon lineup")
        try require(AppIconVariant.allCases.map(\.unlockThreshold) == [0, 5, 20, 50, 100, 200, 500, 1000],
                    "Unexpected usage tiers or icon order")
        let previousIcons: [String: AppIconVariant] = [
            "ocean": .neon, "sunset": .retro, "violet": .starlight, "obsidian": .dew, "gold": .reflection,
            "A2": .neon, "A5": .neon, "E5": .neon, "C4": .starlight, "E4": .dew
        ]
        for (oldID, replacement) in previousIcons {
            let saved = Data(#"{"mainAppActionCount":\#(replacement.unlockThreshold),"selectedIconID":"\#(oldID)"}"#.utf8)
            let snapshot = try JSONDecoder().decode(UsageMilestoneStore.Snapshot.self, from: saved)
            try require(snapshot.selectedIconID == replacement.rawValue && snapshot.totalActionCount == replacement.unlockThreshold,
                        "Icon migration lost selection or uses for \(oldID)")
        }
        try require(AppIconVariant.restored(from: "unavailable") == .classic, "Unknown icon should restore the original")
        let oldSupport = temporary.appendingPathComponent("legacy-icon")
        try fm.createDirectory(at: oldSupport, withIntermediateDirectories: true)
        let oldStats = oldSupport.appendingPathComponent("usage-stats.json")
        try Data(#"{"schemaVersion":1,"mainAppActionCount":5,"absorbedExtensionCopyCount":14,"selectedIconID":"ocean","lastLaunchedVersion":"1.0"}"#.utf8).write(to: oldStats)
        let upgraded = UsageMilestoneStore(appSupportDirectory: oldSupport, extensionUsageFileURL: extUsageFile, backupDefaults: nil)
        try require(!upgraded.handleAppLaunch(currentVersion: "1.0"), "A local rebuild must not trigger the upgrade banner")
        let migratedStats = try JSONDecoder().decode(UsageMilestoneStore.Snapshot.self, from: Data(contentsOf: oldStats))
        try require(migratedStats.schemaVersion == UsageMilestoneStore.Snapshot.currentVersion && migratedStats.totalActionCount == 19 &&
                    upgraded.selectedIconVariant == .neon && upgraded.nextIconToUnlock == .retro,
                    "Same-version migration must keep the selected tier and remaining usage")
        let saved = try Data(contentsOf: oldStats)
        for icon in AppIconVariant.allCases where icon.unlockThreshold > upgraded.totalActionCount {
            try require(!upgraded.canSelectIcon(icon) && !upgraded.selectIconVariant(icon),
                        "Locked icon \(icon.rawValue) must reject selection")
        }
        try require(try Data(contentsOf: oldStats) == saved && upgraded.selectedIconVariant == .neon,
                    "Rejected choices must not overwrite the saved icon")
        upgraded.recordMainAppAction(.fileCreated)
        try require(upgraded.totalActionCount == 20 && upgraded.selectIconVariant(.retro) &&
                    upgraded.unlockedIconCount == 3 && upgraded.nextIconToUnlock == .starlight,
                    "The twentieth use should unlock Retro Cream and keep Star Chaser locked")
        for (id, uses) in [("F1", 50), ("F4", 150), ("C5", 500), ("C5", 999)] {
            let saved = Data(#"{"mainAppActionCount":\#(uses),"selectedIconID":"\#(id)"}"#.utf8)
            try saved.write(to: oldStats)
            let check = UsageMilestoneStore(appSupportDirectory: oldSupport, extensionUsageFileURL: extUsageFile, backupDefaults: nil)
            let expected = AppIconVariant.restored(from: id)
            try require(check.totalActionCount == uses && check.selectedIconVariant == .classic &&
                        check.nextIconToUnlock == expected && !check.canSelectIcon(expected),
                        "A saved selection must not bypass the current threshold for \(id)")
        }
        for icon in AppIconVariant.allCases {
            try require(AppIconVariant.restored(from: icon.rawValue) == icon, "New selection should round trip")
            try require(icon.isUnlocked(for: icon.unlockThreshold), "Icon missing at its usage threshold")
            try require(!icon.isUnlocked(for: icon.unlockThreshold - 1), "Premature icon unlock")
        }

        _ = storeV1.recordMainAppAction(.fileCreated)
        _ = storeV1.recordMainAppAction(.terminalOpened)
        try fm.createDirectory(at: extUsageFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"copyPathCount":3}"#.utf8).write(to: extUsageFile)
        try require(storeV1.syncExtensionUsage() == 5, "Extension copy-path actions should merge cleanly")
        try require(storeV1.unlockedIconCount == 2 && storeV1.nextIconToUnlock == .retro, "Expected one new icon at 5 uses")
        try require(storeV1.selectIconVariant(.neon), "Neon Click should unlock at 5 uses")
        try require(storeV1.selectedIconVariant == .neon, "Selected unlocked icon should persist")
        try require(!storeV1.selectIconVariant(.retro), "Retro Cream should remain locked below 20 uses")

        // Auto-update check throttle & per-version notification deduplication
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        try require(storeV1.shouldPerformAutoUpdateCheck(now: baseDate), "First auto-update check should run")
        storeV1.recordAutoUpdateCheck(at: baseDate)
        try require(!storeV1.shouldPerformAutoUpdateCheck(now: baseDate.addingTimeInterval(3600)), "Check should throttle within 12 hours")
        try require(storeV1.shouldPerformAutoUpdateCheck(now: baseDate.addingTimeInterval(12 * 3600 + 1)), "Check should resume after 12 hours")
        try require(storeV1.shouldNotifyUpdate(version: "v1.1"), "First notification for 1.1 should be allowed")
        storeV1.recordNotifiedUpdate(version: "v1.1")
        try require(!storeV1.shouldNotifyUpdate(version: "1.1"), "Same version should not notify twice")
        try require(storeV1.shouldNotifyUpdate(version: "1.2"), "Newer version should notify again")

        // Simulate upgrading to 1.1 (new store instance, existing files intact)
        let storeV11 = UsageMilestoneStore(
            appSupportDirectory: milestoneSupport,
            extensionUsageFileURL: extUsageFile,
            backupDefaults: testDefaults
        )
        try require(storeV11.handleAppLaunch(currentVersion: "1.1"), "Upgrading 1.0 -> 1.1 should show one-time banner")
        try require(storeV11.totalActionCount == 5, "Usage count must persist continuously across version upgrades")
        try require(storeV11.selectedIconVariant == .neon, "Selected icon must persist continuously across version upgrades")
        storeV11.dismissPostUpdateBanner(for: "1.1")
        try require(!storeV11.shouldShowPostUpdateBanner(for: "1.1"), "Dismissed banner must stay hidden")

        // Simulate extension container reset (copyPathCount drops from 3 back to 2) + stats file missing (backup recovery)
        try Data(#"{"copyPathCount":2}"#.utf8).write(to: extUsageFile)
        try fm.removeItem(at: milestoneSupport.appendingPathComponent("usage-stats.json"))
        let storeRecovered = UsageMilestoneStore(
            appSupportDirectory: milestoneSupport,
            extensionUsageFileURL: extUsageFile,
            backupDefaults: testDefaults
        )
        try require(!storeRecovered.handleAppLaunch(currentVersion: "1.1"), "Relaunching 1.1 after dismiss must not re-show banner")
        try require(storeRecovered.totalActionCount == 7, "Recovered count must stay monotonic after extension container reset")

        // Simulate auto-updater flag triggering banner for a same-version or next-version handoff
        try Data().write(to: milestoneSupport.appendingPathComponent("just-updated.flag"))
        let storeV12 = UsageMilestoneStore(
            appSupportDirectory: milestoneSupport,
            extensionUsageFileURL: extUsageFile,
            backupDefaults: testDefaults
        )
        try require(storeV12.handleAppLaunch(currentVersion: "1.2"), "Auto-updater flag + newer version should trigger banner")
        try require(!fm.fileExists(atPath: milestoneSupport.appendingPathComponent("just-updated.flag").path), "Auto-updater flag should be consumed")
        try require(storeV12.totalActionCount == 7, "Usage count must continue into 1.2")

        print("PASS: file creation, collisions and concurrent writes; category/action ordering, persistence and migration; release notes, update cases, and cross-version usage milestones")
    }
}
