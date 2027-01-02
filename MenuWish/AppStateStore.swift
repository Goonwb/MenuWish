import Foundation

enum AppIconVariant: String, CaseIterable, Sendable {
	case green, orange, blue, purple, pink

	// Carry older selections over to the closest available color.
	static func restored(from id: String) -> Self {
		switch id {
		case "A3", "A4", "sunset", "gold": .orange
		case "C1", "ocean", "A2", "A5", "E5": .blue
		case "C5", "violet", "C4", "obsidian", "E4": .purple
		case "F1", "F2": .pink
		default: Self(rawValue: id) ?? .green
		}
	}

	var resourceName: String { "icon-\(rawValue)" }

	func title(isEnglish: Bool) -> String {
		switch self {
		case .green: isEnglish ? "Green Apple" : "青苹果"
		case .orange: isEnglish ? "Tangerine" : "柑橘"
		case .blue: isEnglish ? "Sky" : "晴空"
		case .purple: isEnglish ? "Wisteria" : "紫藤"
		case .pink: isEnglish ? "Peach" : "蜜桃"
		}
	}
}

/// Keeps app preferences, lifetime action totals and updater state across upgrades.
final class AppStateStore {
	enum MainActionKind: Sendable {
		case fileCreated
		case terminalOpened
	}

	struct Snapshot: Codable, Equatable, Sendable {
		static let currentVersion = 4
		var schemaVersion: Int = Self.currentVersion
		var mainAppActionCount = 0
		var filesCreatedCount = 0
		var terminalOpenedCount = 0
		var absorbedExtensionCopyCount = 0
		var lastSeenExtensionCopyCount = 0
		var selectedIconID: String = AppIconVariant.green.rawValue
		var lastLaunchedVersion: String?
		var pendingWelcomeVersion: String?
		var dismissedWelcomeVersion: String?
		var lastAutoUpdateCheckAt: Double?
		var lastNotifiedUpdateVersion: String?

		var totalActionCount: Int {
			mainAppActionCount + absorbedExtensionCopyCount
		}

		init() {}

		init(from decoder: Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)
			func count(_ key: CodingKeys) throws -> Int {
				max(0, try container.decodeIfPresent(Int.self, forKey: key) ?? 0)
			}
			schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
			mainAppActionCount = try count(.mainAppActionCount)
			filesCreatedCount = try count(.filesCreatedCount)
			terminalOpenedCount = try count(.terminalOpenedCount)
			absorbedExtensionCopyCount = try count(.absorbedExtensionCopyCount)
			lastSeenExtensionCopyCount = try count(.lastSeenExtensionCopyCount)
			let savedID = try container.decodeIfPresent(String.self, forKey: .selectedIconID)
			selectedIconID = AppIconVariant.restored(from: savedID ?? AppIconVariant.green.rawValue).rawValue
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
		appSupportDirectory: URL = AppStateStore.defaultAppSupportDirectory,
		extensionUsageFileURL: URL = AppStateStore.defaultExtensionUsageFileURL,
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
		AppIconVariant(rawValue: snapshot.selectedIconID) ?? .green
	}

	func selectIconVariant(_ variant: AppIconVariant) {
		guard snapshot.selectedIconID != variant.rawValue else { return }
		snapshot.selectedIconID = variant.rawValue
		save()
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

		let old = snapshot
		let upgraded = old.lastLaunchedVersion.map { UpdateChecker.isNewerVersion(currentVersion, than: $0) } ?? false
		snapshot.schemaVersion = max(old.schemaVersion, Snapshot.currentVersion)
		if hasJustUpdatedFlag || (upgraded && old.dismissedWelcomeVersion != currentVersion) {
			if old.dismissedWelcomeVersion == currentVersion { snapshot.dismissedWelcomeVersion = nil }
			snapshot.pendingWelcomeVersion = currentVersion
		} else if old.pendingWelcomeVersion != currentVersion {
			snapshot.pendingWelcomeVersion = nil
		}
		snapshot.lastLaunchedVersion = currentVersion
		if hasJustUpdatedFlag || old != snapshot || !fm.fileExists(atPath: statsFileURL.path) { save() }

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
	func syncExtensionUsage() -> Int {
		guard let data = try? Data(contentsOf: extensionUsageFileURL),
			  let decoded = try? JSONDecoder().decode(FinderUsage.self, from: data),
			  decoded.copyPathCount >= 0, decoded.copyPathCount != snapshot.lastSeenExtensionCopyCount
		else { return snapshot.totalActionCount }

		let previous = snapshot.lastSeenExtensionCopyCount
		let count = decoded.copyPathCount
		snapshot.absorbedExtensionCopyCount += count < previous ? count : count - previous
		snapshot.lastSeenExtensionCopyCount = count
		save()
		return snapshot.totalActionCount
	}

	/// Records a successful action executed by the main app.
	@discardableResult
	func recordMainAppAction(_ kind: MainActionKind = .fileCreated) -> Int {
		_ = syncExtensionUsage()
		snapshot.mainAppActionCount += 1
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

		guard let fileSnapshot else { return defaultsSnapshot ?? Snapshot() }
		guard let defaultsSnapshot else { return fileSnapshot }
		return reconcile(primary: fileSnapshot, backup: defaultsSnapshot)
	}

	private static func decodeSnapshot(from data: Data?) -> Snapshot? {
		data.flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
	}

	private static func reconcile(primary: Snapshot, backup: Snapshot) -> Snapshot {
		var merged = primary
		merged.mainAppActionCount = max(primary.mainAppActionCount, backup.mainAppActionCount)
		merged.filesCreatedCount = max(primary.filesCreatedCount, backup.filesCreatedCount)
		merged.terminalOpenedCount = max(primary.terminalOpenedCount, backup.terminalOpenedCount)
		if backup.absorbedExtensionCopyCount > primary.absorbedExtensionCopyCount {
			merged.absorbedExtensionCopyCount = backup.absorbedExtensionCopyCount
			merged.lastSeenExtensionCopyCount = backup.lastSeenExtensionCopyCount
		}
		merged.lastLaunchedVersion = primary.lastLaunchedVersion ?? backup.lastLaunchedVersion
		merged.pendingWelcomeVersion = primary.pendingWelcomeVersion ?? backup.pendingWelcomeVersion
		merged.dismissedWelcomeVersion = primary.dismissedWelcomeVersion ?? backup.dismissedWelcomeVersion
		merged.lastAutoUpdateCheckAt = primary.lastAutoUpdateCheckAt ?? backup.lastAutoUpdateCheckAt
		merged.lastNotifiedUpdateVersion = primary.lastNotifiedUpdateVersion ?? backup.lastNotifiedUpdateVersion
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
			NSLog("MenuWish state save failed: \(error.localizedDescription)")
		}

		if let backupDefaults {
			backupDefaults.set(data, forKey: Self.backupDefaultsKey)
			backupDefaults.synchronize()
		}
	}
}
