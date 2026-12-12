import Foundation

enum AppIconVariant: String, CaseIterable, Equatable, Sendable {
    case classic
    case neon = "A3"
    case retro = "A4"
    case starlight = "C1"
    case bloom = "F1"
    case dew = "F4"
    case ladybug = "F2"
    case reflection = "C5"

    // Translate saved names only. Eligibility always follows the current thresholds.
    static func restored(from id: String) -> Self {
        switch id {
        case "ocean", "A2", "A5", "E5": return .neon
        case "sunset": return .retro
        case "violet", "C4": return .starlight
        case "obsidian", "E4": return .dew
        case "gold": return .reflection
        default: return Self(rawValue: id) ?? .classic
        }
    }

    var unlockThreshold: Int {
        switch self {
        case .classic: return 0
        case .neon: return 5
        case .retro: return 20
        case .starlight: return 50
        case .bloom: return 100
        case .dew: return 200
        case .ladybug: return 500
        case .reflection: return 1000
        }
    }

    var resourceName: String { "icon-\(rawValue)" }

    func resourceDirectories(tahoe: Bool) -> [String] {
        return tahoe ? ["AppIcons/Tahoe", "AppIcons/Sequoia"] : ["AppIcons/Sequoia"]
    }

    func title(isEnglish: Bool) -> String {
        switch self {
        case .classic: return isEnglish ? "Classic Emerald" : "翡翠原版"
        case .neon: return isEnglish ? "Neon Click" : "荧光特写"
        case .retro: return isEnglish ? "Retro Cream" : "奶油方鼠"
        case .starlight: return isEnglish ? "Star Chaser" : "追星"
        case .bloom: return isEnglish ? "Bloom" : "花蕊"
        case .dew: return isEnglish ? "Dewdrop" : "叶上露珠"
        case .ladybug: return isEnglish ? "Ladybug" : "瓢虫"
        case .reflection: return isEnglish ? "Star Reflection" : "星河倒影"
        }
    }

    func isUnlocked(for totalCount: Int) -> Bool {
        totalCount >= unlockThreshold
    }
}

/// Persists monotonic usage milestones, selected app icon variant, auto-update check timestamps,
/// and post-update greeting state outside the app bundle so everything stays continuous across updates.
final class UsageMilestoneStore {
    enum MainActionKind: Sendable {
        case fileCreated
        case terminalOpened
    }

    struct Snapshot: Codable, Equatable, Sendable {
        static let currentVersion = 3
        var schemaVersion: Int = Self.currentVersion
        var mainAppActionCount: Int = 0
        var filesCreatedCount: Int = 0
        var terminalOpenedCount: Int = 0
        var absorbedExtensionCopyCount: Int = 0
        var lastSeenExtensionCopyCount: Int = 0
        var daily: [Int: Int] = [:]
        var selectedIconID: String = AppIconVariant.classic.rawValue
        var lastLaunchedVersion: String? = nil
        var pendingWelcomeVersion: String? = nil
        var dismissedWelcomeVersion: String? = nil
        var lastAutoUpdateCheckAt: Double? = nil
        var lastNotifiedUpdateVersion: String? = nil

        var totalActionCount: Int {
            mainAppActionCount + absorbedExtensionCopyCount
        }

        enum CodingKeys: String, CodingKey {
            case schemaVersion
            case mainAppActionCount
            case filesCreatedCount
            case terminalOpenedCount
            case absorbedExtensionCopyCount
            case lastSeenExtensionCopyCount
            case daily
            case selectedIconID
            case lastLaunchedVersion
            case pendingWelcomeVersion
            case dismissedWelcomeVersion
            case lastAutoUpdateCheckAt
            case lastNotifiedUpdateVersion
        }

        init() {}

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
            mainAppActionCount = max(0, try container.decodeIfPresent(Int.self, forKey: .mainAppActionCount) ?? 0)
            filesCreatedCount = max(0, try container.decodeIfPresent(Int.self, forKey: .filesCreatedCount) ?? 0)
            terminalOpenedCount = max(0, try container.decodeIfPresent(Int.self, forKey: .terminalOpenedCount) ?? 0)
            absorbedExtensionCopyCount = max(0, try container.decodeIfPresent(Int.self, forKey: .absorbedExtensionCopyCount) ?? 0)
            lastSeenExtensionCopyCount = max(0, try container.decodeIfPresent(Int.self, forKey: .lastSeenExtensionCopyCount) ?? 0)
            daily = (try? container.decode([Int: Int].self, forKey: .daily)) ?? [:]
            let savedID = try container.decodeIfPresent(String.self, forKey: .selectedIconID)
            selectedIconID = AppIconVariant.restored(from: savedID ?? AppIconVariant.classic.rawValue).rawValue
            lastLaunchedVersion = try container.decodeIfPresent(String.self, forKey: .lastLaunchedVersion)
            pendingWelcomeVersion = try container.decodeIfPresent(String.self, forKey: .pendingWelcomeVersion)
            dismissedWelcomeVersion = try container.decodeIfPresent(String.self, forKey: .dismissedWelcomeVersion)
            lastAutoUpdateCheckAt = try container.decodeIfPresent(Double.self, forKey: .lastAutoUpdateCheckAt)
            lastNotifiedUpdateVersion = try container.decodeIfPresent(String.self, forKey: .lastNotifiedUpdateVersion)
        }
    }

    private static let backupDefaultsKey = "com.codex.MenuWish.usageMilestones.v1"
    private static let extensionContainerIdentifier = "com.codex.RightMenuMini.FinderExtension"

    static var defaultAppSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("MenuWish", isDirectory: true)
    }

    static var defaultExtensionUsageFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers", isDirectory: true)
            .appendingPathComponent(extensionContainerIdentifier, isDirectory: true)
            .appendingPathComponent("Data/Library/Application Support/MenuWish/extension-usage.json")
    }

    private let appSupportDirectory: URL
    private let statsFileURL: URL
    private let justUpdatedFlagURL: URL
    private let extensionUsageFileURL: URL
    private let backupDefaults: UserDefaults?
    private var snapshot: Snapshot

    init(
        appSupportDirectory: URL = UsageMilestoneStore.defaultAppSupportDirectory,
        extensionUsageFileURL: URL = UsageMilestoneStore.defaultExtensionUsageFileURL,
        backupDefaults: UserDefaults? = .standard
    ) {
        self.appSupportDirectory = appSupportDirectory
        self.statsFileURL = appSupportDirectory.appendingPathComponent("usage-stats.json")
        self.justUpdatedFlagURL = appSupportDirectory.appendingPathComponent("just-updated.flag")
        self.extensionUsageFileURL = extensionUsageFileURL
        self.backupDefaults = backupDefaults
        self.snapshot = Self.loadInitialSnapshot(statsFileURL: statsFileURL, backupDefaults: backupDefaults)
    }

    var totalActionCount: Int {
        snapshot.totalActionCount
    }

    var selectedIconVariant: AppIconVariant {
        guard let variant = AppIconVariant(rawValue: snapshot.selectedIconID),
              canSelectIcon(variant) else {
            return .classic
        }
        return variant
    }

    var unlockedIconCount: Int {
        AppIconVariant.allCases.filter { $0.isUnlocked(for: totalActionCount) }.count
    }

    var nextIconToUnlock: AppIconVariant? {
        AppIconVariant.allCases.first { !$0.isUnlocked(for: totalActionCount) }
    }

    var currentSnapshot: Snapshot {
        snapshot
    }

    func canSelectIcon(_ variant: AppIconVariant) -> Bool {
        variant.isUnlocked(for: totalActionCount)
    }

    @discardableResult
    func selectIconVariant(_ variant: AppIconVariant) -> Bool {
        guard canSelectIcon(variant) else { return false }
        guard snapshot.selectedIconID != variant.rawValue else { return true }
        snapshot.selectedIconID = variant.rawValue
        save()
        return true
    }

    /// Reconciles extension usage, checks whether this launch followed an upgrade, and records the active version.
    @discardableResult
    func handleAppLaunch(currentVersion: String) -> Bool {
        _ = syncExtensionUsage()

        let fm = FileManager.default
        let hasJustUpdatedFlag = fm.fileExists(atPath: justUpdatedFlagURL.path)
        if hasJustUpdatedFlag {
            try? fm.removeItem(at: justUpdatedFlagURL)
        }

        let upgradedByVersion: Bool
        if let previous = snapshot.lastLaunchedVersion {
            upgradedByVersion = UpdateChecker.isNewerVersion(currentVersion, than: previous)
        } else {
            upgradedByVersion = false
        }

        // Persist migrated icon IDs even when a local rebuild keeps the same app version.
        var changed = false
        if snapshot.schemaVersion < Snapshot.currentVersion {
            snapshot.schemaVersion = Snapshot.currentVersion
            changed = true
        }
        if hasJustUpdatedFlag {
            if snapshot.dismissedWelcomeVersion == currentVersion {
                snapshot.dismissedWelcomeVersion = nil
            }
            snapshot.pendingWelcomeVersion = currentVersion
            changed = true
        } else if upgradedByVersion, snapshot.dismissedWelcomeVersion != currentVersion {
            if snapshot.pendingWelcomeVersion != currentVersion {
                snapshot.pendingWelcomeVersion = currentVersion
                changed = true
            }
        } else if let pending = snapshot.pendingWelcomeVersion, pending != currentVersion {
            snapshot.pendingWelcomeVersion = nil
            changed = true
        }

        if snapshot.lastLaunchedVersion != currentVersion {
            snapshot.lastLaunchedVersion = currentVersion
            changed = true
        }

        if changed || !fm.fileExists(atPath: statsFileURL.path) {
            save()
        }

        return shouldShowPostUpdateBanner(for: currentVersion)
    }

    func shouldShowPostUpdateBanner(for currentVersion: String) -> Bool {
        snapshot.pendingWelcomeVersion == currentVersion && snapshot.dismissedWelcomeVersion != currentVersion
    }

    func dismissPostUpdateBanner(for currentVersion: String) {
        snapshot.pendingWelcomeVersion = nil
        snapshot.dismissedWelcomeVersion = currentVersion
        save()
    }

    // MARK: - Auto Update Check State

    func shouldPerformAutoUpdateCheck(now: Date = Date(), minimumInterval: TimeInterval = 12 * 3600) -> Bool {
        guard let last = snapshot.lastAutoUpdateCheckAt else { return true }
        return now.timeIntervalSince1970 - last >= minimumInterval
    }

    func recordAutoUpdateCheck(at date: Date = Date()) {
        snapshot.lastAutoUpdateCheckAt = date.timeIntervalSince1970
        save()
    }

    func shouldNotifyUpdate(version: String) -> Bool {
        let normalized = UpdateChecker.normalizedVersionString(version)
        guard let previous = snapshot.lastNotifiedUpdateVersion else { return true }
        return !UpdateChecker.versionsEqual(previous, normalized)
    }

    func recordNotifiedUpdate(version: String) {
        snapshot.lastNotifiedUpdateVersion = UpdateChecker.normalizedVersionString(version)
        save()
    }

    // MARK: - Usage Tracking

    /// Absorbs copy-path actions recorded inside the sandboxed Finder extension container.
    /// Strictly monotonic: if the extension container was cleared/recreated, prior totals are preserved.
    @discardableResult
    func syncExtensionUsage(at date: Date = Date()) -> Int {
        let window = UsageActivity(endingAt: date)
        let previousDays = snapshot.daily.count
        snapshot.daily = window.recent(snapshot.daily)
        guard let data = try? Data(contentsOf: extensionUsageFileURL),
              let decoded = try? JSONDecoder().decode(FinderUsage.self, from: data),
              decoded.copyPathCount >= 0, decoded.copyPathCount != snapshot.lastSeenExtensionCopyCount else {
            if previousDays != snapshot.daily.count { save() }
            return snapshot.totalActionCount
        }

        let last = snapshot.lastSeenExtensionCopyCount
        var pending = decoded.copyPathCount < last ? decoded.copyPathCount : decoded.copyPathCount - last
        snapshot.absorbedExtensionCopyCount += pending
        snapshot.lastSeenExtensionCopyCount = decoded.copyPathCount
        // Consume only the new tail of Finder's counter. Never assign undated uses to today.
        for (day, count) in window.recent(decoded.daily ?? [:]).sorted(by: { $0.key > $1.key }) {
            guard pending > 0 else { break }
            let added = min(pending, count)
            snapshot.daily[day, default: 0] += added
            pending -= added
        }
        save()
        return snapshot.totalActionCount
    }

    /// Records a successful action executed by the main app (file creation, opening Terminal).
    @discardableResult
    func recordMainAppAction(_ kind: MainActionKind = .fileCreated, at date: Date = Date()) -> Int {
        _ = syncExtensionUsage(at: date)
        snapshot.mainAppActionCount += 1
        snapshot.daily[UsageActivity(endingAt: date).key(date), default: 0] += 1
        switch kind {
        case .fileCreated:
            snapshot.filesCreatedCount += 1
        case .terminalOpened:
            snapshot.terminalOpenedCount += 1
        }
        save()
        return snapshot.totalActionCount
    }

    // MARK: - Friendly Copy

    func starRowDetail(isEnglish: Bool) -> String {
        Self.starRowDetail(count: totalActionCount, isEnglish: isEnglish)
    }

    static func starRowDetail(count: Int, isEnglish: Bool) -> String {
        if isEnglish {
            switch count {
            case 0:
                return "If it feels handy, a GitHub Star means a lot ✨"
            case 1:
                return "Helped with your first action—a Star means a lot ✨"
            case 2...9:
                return "Helped with \(count) actions—consider a GitHub Star ✨"
            case 10...49:
                return "Saved you \(count) trips already—a GitHub Star keeps it going ✨"
            case 50...199:
                return "\(count) actions together! Drop a GitHub Star if you love it ✨"
            default:
                return "\(count) actions and counting! Star on GitHub to spread the word ✨"
            }
        } else {
            switch count {
            case 0:
                return "如果觉得顺手，欢迎去 GitHub 点颗 Star 支持一下 ✨"
            case 1...9:
                return "已帮你完成 \(count) 次右键操作，觉得好用就点颗 Star 吧 ✨"
            case 10...49:
                return "已悄悄帮你省下 \(count) 次折腾，去 GitHub 点颗 Star 鼓励一下吧 ✨"
            case 50...199:
                return "已经陪你干了 \(count) 次活！喜欢的话去点颗 Star 吧 ✨"
            default:
                return "累计完成 \(count) 次操作！点颗 Star 让更多人发现它 ✨"
            }
        }
    }

    // MARK: - Persistence

    private static func loadInitialSnapshot(statsFileURL: URL, backupDefaults: UserDefaults?) -> Snapshot {
        let fileSnapshot = decodeSnapshot(from: try? Data(contentsOf: statsFileURL))
        let defaultsSnapshot = decodeSnapshot(from: backupDefaults?.data(forKey: backupDefaultsKey))

        switch (fileSnapshot, defaultsSnapshot) {
        case let (.some(file), .some(backup)):
            return reconcile(primary: file, backup: backup)
        case let (.some(file), .none):
            return file
        case let (.none, .some(backup)):
            return backup
        case (.none, .none):
            return Snapshot()
        }
    }

    private static func decodeSnapshot(from data: Data?) -> Snapshot? {
        guard let data, let decoded = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return nil
        }
        return decoded
    }

    private static func reconcile(primary: Snapshot, backup: Snapshot) -> Snapshot {
        var merged = primary
        merged.daily.merge(backup.daily, uniquingKeysWith: max)
        merged.mainAppActionCount = max(primary.mainAppActionCount, backup.mainAppActionCount)
        merged.filesCreatedCount = max(primary.filesCreatedCount, backup.filesCreatedCount)
        merged.terminalOpenedCount = max(primary.terminalOpenedCount, backup.terminalOpenedCount)
        if backup.absorbedExtensionCopyCount > primary.absorbedExtensionCopyCount {
            merged.absorbedExtensionCopyCount = backup.absorbedExtensionCopyCount
            merged.lastSeenExtensionCopyCount = backup.lastSeenExtensionCopyCount
        }
        if merged.lastLaunchedVersion == nil {
            merged.lastLaunchedVersion = backup.lastLaunchedVersion
        }
        if merged.pendingWelcomeVersion == nil {
            merged.pendingWelcomeVersion = backup.pendingWelcomeVersion
        }
        if merged.dismissedWelcomeVersion == nil {
            merged.dismissedWelcomeVersion = backup.dismissedWelcomeVersion
        }
        if merged.lastAutoUpdateCheckAt == nil {
            merged.lastAutoUpdateCheckAt = backup.lastAutoUpdateCheckAt
        }
        if merged.lastNotifiedUpdateVersion == nil {
            merged.lastNotifiedUpdateVersion = backup.lastNotifiedUpdateVersion
        }
        return merged
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }

        do {
            try FileManager.default.createDirectory(at: appSupportDirectory, withIntermediateDirectories: true)
            try data.write(to: statsFileURL, options: .atomic)
        } catch {
            NSLog("MenuWish usage milestone save failed: \(error.localizedDescription)")
        }

        if let backupDefaults {
            backupDefaults.set(data, forKey: Self.backupDefaultsKey)
            backupDefaults.synchronize()
        }
    }
}
