import Foundation
import CryptoKit

/// Only a complete, checksummed ZIP or DMG from this repository can be downloaded in-app.
struct ReleaseInstaller: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case zip
        case dmg
    }

    struct Asset: Decodable {
        let name: String
        let browser_download_url: URL
        let size: Int64
        let digest: String?
        let state: String
    }

    let url: URL
    let name: String
    let size: Int64
    let sha256: String
    let kind: Kind

    init?(asset: Asset, tag: String) {
        let version = UpdateChecker.normalizedVersionString(tag)
        let expectedZip = "MenuWish-\(version).zip"
        let expectedDmg = "MenuWish-\(version).dmg"
        let kind: Kind
        if asset.name == expectedZip {
            kind = .zip
        } else if asset.name == expectedDmg {
            kind = .dmg
        } else {
            return nil
        }

        let name = asset.name
        let url = asset.browser_download_url
        guard asset.state == "uploaded",
              url.scheme == "https", url.host == "github.com", url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil,
              url.path == "/Goonwb/MenuWish/releases/download/\(tag)/\(name)",
              asset.size > 0, asset.size <= 200_000_000,
              let digest = asset.digest, digest.hasPrefix("sha256:") else { return nil }
        let hash = String(digest.dropFirst(7))
        guard hash.count == 64, hash.allSatisfy({ "0123456789abcdef".contains($0) }) else { return nil }
        self.url = url
        self.name = name
        self.size = asset.size
        self.sha256 = hash
        self.kind = kind
    }
}

struct PreparedUpdate: Sendable {
    let stagingRoot: URL
    let stagedAppURL: URL
    let archiveURL: URL
    let target: UpdateInstallTarget
}

struct UpdateInstallTarget: Sendable {
    let destinationURL: URL
    let requiresElevation: Bool
    let isRelocatingToApplications: Bool
}

enum UpdateDownloadError: Error, Sendable {
    case invalidResponse
    case invalidSize
    case invalidChecksum
    case cannotMount
    case cannotExtract
    case invalidAppBundle
    case invalidCodeSignature
    case authorizationCanceled
    case installFailed
}

enum UpdateDownload {
    private static let expectedBundleIdentifier = "com.codex.RightMenuMini"
    private static let extensionBundleIdentifier = "com.codex.RightMenuMini.FinderExtension"
    private static let expectedAppName = "MenuWish.app"
    private static let expectedExtensionRelativePath = "Contents/PlugIns/MenuWishFinderExtension.appex"

    static func download(
        _ installer: ReleaseInstaller,
        progress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> URL {
        try Task.checkCancellation()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 600
        let delegate = DownloadProgress(expectedSize: installer.size, progress: progress)
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: installer.url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("MenuWish", forHTTPHeaderField: "User-Agent")

        let (temporary, response) = try await session.download(for: request, delegate: delegate)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Task.checkCancellation()

        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              DownloadProgress.allowedURL(http.url) else {
            throw UpdateDownloadError.invalidResponse
        }
        try validate(temporary, installer: installer)
        try Task.checkCancellation()

        let folder = try updatesCacheRoot()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(installer.name)
        do {
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return destination
    }

    static func validate(_ file: URL, installer: ReleaseInstaller) throws {
        let values = try FileManager.default.attributesOfItem(atPath: file.path)
        guard values[.type] as? FileAttributeType == .typeRegular,
              (values[.size] as? NSNumber)?.int64Value == installer.size else {
            throw UpdateDownloadError.invalidSize
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == installer.sha256 else {
            throw UpdateDownloadError.invalidChecksum
        }
    }

    /// Extracts or mounts the verified archive, copies MenuWish.app into a staging folder,
    /// and verifies its bundle metadata and code signature before touching the installed app.
    static func prepareUpdate(
        archiveURL: URL,
        installer: ReleaseInstaller,
        expectedVersion: String,
        currentBundleURL: URL
    ) async throws -> PreparedUpdate {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            try validate(archiveURL, installer: installer)

            let stagingRoot = archiveURL.deletingLastPathComponent()
            let extractDir = stagingRoot.appendingPathComponent("extracted", isDirectory: true)
            try? FileManager.default.removeItem(at: extractDir)
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

            let stagedAppURL = extractDir.appendingPathComponent(expectedAppName, isDirectory: true)

            switch installer.kind {
            case .zip:
                let status = try runProcess(
                    "/usr/bin/ditto",
                    arguments: ["-x", "-k", archiveURL.path, extractDir.path]
                )
                guard status == 0 else {
                    throw UpdateDownloadError.cannotExtract
                }
            case .dmg:
                let mountPoint = try mountSync(archiveURL)
                defer { detachSync(mountPoint) }
                let mountedApp = mountPoint.appendingPathComponent(expectedAppName, isDirectory: true)
                guard isRealDirectory(mountedApp) else {
                    throw UpdateDownloadError.invalidAppBundle
                }
                let status = try runProcess(
                    "/usr/bin/ditto",
                    arguments: [mountedApp.path, stagedAppURL.path]
                )
                guard status == 0 else {
                    throw UpdateDownloadError.cannotExtract
                }
            }

            try Task.checkCancellation()
            try verifyStagedApp(stagedAppURL, expectedVersion: expectedVersion)

            let target = resolveInstallTarget(currentBundleURL: currentBundleURL)
            return PreparedUpdate(
                stagingRoot: stagingRoot,
                stagedAppURL: stagedAppURL,
                archiveURL: archiveURL,
                target: target
            )
        }.value
    }

    /// Launches a detached helper script that waits for this process to terminate,
    /// atomically swaps MenuWish.app (with rollback on failure), re-registers the
    /// Finder Sync extension, and relaunches the updated app.
    static func launchInstallerAndPrepareQuit(for prepared: PreparedUpdate) async throws {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            guard isRealDirectory(prepared.stagedAppURL) else {
                throw UpdateDownloadError.invalidAppBundle
            }

            let scriptURL = prepared.stagingRoot.appendingPathComponent("install-update.zsh")
            try updaterScriptSource.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

            let logURL = try updatesCacheRoot().appendingPathComponent("last-update.log")
            let appSupportDir = UsageMilestoneStore.defaultAppSupportDirectory.path
            let parentPID = String(ProcessInfo.processInfo.processIdentifier)
            let consoleUser = NSUserName()
            let scriptArgs = [
                scriptURL.path,
                parentPID,
                prepared.stagedAppURL.path,
                prepared.target.destinationURL.path,
                prepared.stagingRoot.path,
                extensionBundleIdentifier,
                consoleUser,
                appSupportDir
            ]

            if prepared.target.requiresElevation {
                try launchPrivilegedUpdater(scriptArgs: scriptArgs, logPath: logURL.path)
            } else {
                try launchDirectUpdater(scriptArgs: scriptArgs, logURL: logURL)
            }
        }.value
    }

    /// Mount without opening anything from the image. Used as manual fallback for DMG archives.
    static func mount(_ file: URL, installer: ReleaseInstaller) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            try validate(file, installer: installer)
            return try mountSync(file)
        }.value
    }

    static func discard(_ file: URL) {
        // Only called with the unique cache URL returned by download().
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    // MARK: - Helpers

    private static func updatesCacheRoot() throws -> URL {
        let root = try FileManager.default.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("MenuWish/Updates", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private static func resolveInstallTarget(currentBundleURL: URL) -> UpdateInstallTarget {
        let resolved = currentBundleURL.resolvingSymlinksInPath().standardizedFileURL
        let isTranslocated = resolved.path.contains("/AppTranslocation/")
        let isReadOnlyVolume = (try? resolved.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
        let isAppBundle = resolved.pathExtension.lowercased() == "app"

        let destination: URL
        let relocating: Bool
        if isTranslocated || isReadOnlyVolume || !isAppBundle {
            destination = URL(fileURLWithPath: "/Applications/\(expectedAppName)", isDirectory: true)
            relocating = true
        } else {
            destination = resolved
            relocating = false
        }

        let parentDir = destination.deletingLastPathComponent()
        let fm = FileManager.default
        let parentWritable = fm.isWritableFile(atPath: parentDir.path)
        let targetWritable = !fm.fileExists(atPath: destination.path) || fm.isWritableFile(atPath: destination.path)
        let requiresElevation = !(parentWritable && targetWritable)

        return UpdateInstallTarget(
            destinationURL: destination,
            requiresElevation: requiresElevation,
            isRelocatingToApplications: relocating
        )
    }

    private static func isRealDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true,
              values.isSymbolicLink != true else {
            return false
        }
        return true
    }

    private static func verifyStagedApp(_ appURL: URL, expectedVersion: String) throws {
        guard isRealDirectory(appURL) else {
            throw UpdateDownloadError.invalidAppBundle
        }

        let infoPlistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleID = plist["CFBundleIdentifier"] as? String,
              bundleID == expectedBundleIdentifier,
              let executable = plist["CFBundleExecutable"] as? String,
              !executable.isEmpty,
              let shortVersion = plist["CFBundleShortVersionString"] as? String,
              UpdateChecker.versionsEqual(shortVersion, expectedVersion) else {
            throw UpdateDownloadError.invalidAppBundle
        }

        let executableURL = appURL.appendingPathComponent("Contents/MacOS/\(executable)")
        let extensionURL = appURL.appendingPathComponent(expectedExtensionRelativePath, isDirectory: true)
        guard FileManager.default.isExecutableFile(atPath: executableURL.path),
              isRealDirectory(extensionURL) else {
            throw UpdateDownloadError.invalidAppBundle
        }

        let signStatus = try runProcess(
            "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", appURL.path]
        )
        guard signStatus == 0 else {
            throw UpdateDownloadError.invalidCodeSignature
        }
    }

    private static func mountSync(_ file: URL) throws -> URL {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["attach", "-readonly", "-nobrowse", "-noautoopen", "-plist", file.path]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let path = entities.compactMap({ $0["mount-point"] as? String }).first else {
            throw UpdateDownloadError.cannotMount
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private static func detachSync(_ mountPoint: URL) {
        _ = try? runProcess("/usr/bin/hdiutil", arguments: ["detach", "-force", mountPoint.path])
    }

    @discardableResult
    private static func runProcess(_ executable: String, arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private static func launchDirectUpdater(scriptArgs: [String], logURL: URL) throws {
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let logHandle = try FileHandle(forWritingTo: logURL)
        try logHandle.truncate(atOffset: 0)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        process.arguments = ["/bin/zsh"] + scriptArgs
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = logHandle
        process.standardError = logHandle
        try process.run()
        try? logHandle.close()
    }

    private static func launchPrivilegedUpdater(scriptArgs: [String], logPath: String) throws {
        let appleScript = """
        on run argv
            set scriptPath to item 1 of argv
            set parentPid to item 2 of argv
            set stagedApp to item 3 of argv
            set targetApp to item 4 of argv
            set stagingRoot to item 5 of argv
            set extensionId to item 6 of argv
            set consoleUser to item 7 of argv
            set appSupportDir to item 8 of argv
            set logPath to item 9 of argv
            set cmd to "/usr/bin/nohup /bin/zsh " & quoted form of scriptPath & " " & quoted form of parentPid & " " & quoted form of stagedApp & " " & quoted form of targetApp & " " & quoted form of stagingRoot & " " & quoted form of extensionId & " " & quoted form of consoleUser & " " & quoted form of appSupportDir & " </dev/null >" & quoted form of logPath & " 2>&1 &"
            do shell script cmd with administrator privileges
        end run
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", appleScript, "--"] + scriptArgs + [logPath]
        process.standardInput = FileHandle.nullDevice
        let errorPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        try process.run()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let message = String(data: errorData, encoding: .utf8) ?? ""
            if message.contains("-128") || message.localizedCaseInsensitiveContains("User canceled") {
                throw UpdateDownloadError.authorizationCanceled
            }
            throw UpdateDownloadError.installFailed
        }
    }

    private static let updaterScriptSource = #"""
    #!/bin/zsh
    set -euo pipefail
    trap '' HUP

    PARENT_PID="$1"
    STAGED_APP="$2"
    TARGET_APP="$3"
    STAGING_ROOT="$4"
    EXTENSION_ID="$5"
    CONSOLE_USER="${6:-}"
    APP_SUPPORT_DIR="${7:-}"

    TARGET_DIR="$(/usr/bin/dirname "$TARGET_APP")"
    TARGET_BASE="$(/usr/bin/basename "$TARGET_APP")"
    STAGE_IN_TARGET="${TARGET_DIR}/.${TARGET_BASE}.updating.$$"
    BACKUP_APP="${TARGET_DIR}/.${TARGET_BASE}.backup.$$"
    EXTENSION_PATH="${TARGET_APP}/Contents/PlugIns/MenuWishFinderExtension.appex"
    SUCCEEDED=0

    run_as_user() {
      if [[ "$(/usr/bin/id -u)" -eq 0 && -n "$CONSOLE_USER" ]]; then
        local USER_UID
        USER_UID="$(/usr/bin/id -u "$CONSOLE_USER")"
        /bin/launchctl asuser "$USER_UID" /usr/bin/sudo -u "$CONSOLE_USER" "$@"
      else
        "$@"
      fi
    }

    cleanup() {
      /bin/rm -rf "$STAGE_IN_TARGET" "$STAGING_ROOT" 2>/dev/null || true
      if (( SUCCEEDED == 0 )) && ! /bin/kill -0 "$PARENT_PID" 2>/dev/null && [[ -d "$TARGET_APP" ]]; then
        run_as_user /usr/bin/open "$TARGET_APP" 2>/dev/null || true
      fi
    }
    trap cleanup EXIT

    # Wait for the running MenuWish process to quit cleanly (up to 15 seconds).
    WAIT_COUNT=0
    while /bin/kill -0 "$PARENT_PID" 2>/dev/null; do
      if (( WAIT_COUNT >= 100 )); then
        /bin/kill -TERM "$PARENT_PID" 2>/dev/null || true
      fi
      if (( WAIT_COUNT >= 150 )); then
        exit 1
      fi
      /bin/sleep 0.1
      WAIT_COUNT=$((WAIT_COUNT + 1))
    done

    # Stop running Finder Sync extension so its bundle can be swapped cleanly.
    /usr/bin/killall MenuWishFinderExtension 2>/dev/null || true
    /bin/sleep 0.2

    # Copy staged app beside the target and verify before touching the existing bundle.
    /usr/bin/ditto "$STAGED_APP" "$STAGE_IN_TARGET"
    /usr/bin/codesign --verify --deep --strict "$STAGE_IN_TARGET"

    # Atomic swap with immediate rollback if the replacement move fails.
    HAD_EXISTING=0
    if [[ -e "$TARGET_APP" ]]; then
      HAD_EXISTING=1
      /bin/mv "$TARGET_APP" "$BACKUP_APP"
    fi

    if ! /bin/mv "$STAGE_IN_TARGET" "$TARGET_APP"; then
      if (( HAD_EXISTING == 1 )) && [[ -e "$BACKUP_APP" && ! -e "$TARGET_APP" ]]; then
        /bin/mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
      fi
      exit 1
    fi

    if (( HAD_EXISTING == 1 )); then
      /bin/rm -rf "$BACKUP_APP" 2>/dev/null || true
    fi

    # Refresh LaunchServices and Finder Sync extension registration.
    run_as_user /System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister -f -R -trusted "$TARGET_APP" 2>/dev/null || true

    if [[ -d "$EXTENSION_PATH" ]]; then
      {
        run_as_user /usr/bin/pluginkit -m -A -v -p com.apple.FinderSync -i "$EXTENSION_ID" 2>/dev/null || true
      } | while IFS=$'\t' read -r _ _ _ REGISTERED_PATH; do
        if [[ -n "$REGISTERED_PATH" && "$REGISTERED_PATH" != "$EXTENSION_PATH" ]]; then
          run_as_user /usr/bin/pluginkit -r "$REGISTERED_PATH" 2>/dev/null || true
        fi
      done || true
      run_as_user /usr/bin/pluginkit -a "$EXTENSION_PATH" 2>/dev/null || true
    fi

    # Leave a one-time flag so the newly launched app can display a subtle post-update greeting.
    if [[ -n "$APP_SUPPORT_DIR" ]]; then
      run_as_user /bin/mkdir -p "$APP_SUPPORT_DIR" 2>/dev/null || true
      run_as_user /usr/bin/touch "${APP_SUPPORT_DIR}/just-updated.flag" 2>/dev/null || true
    fi

    # Launch the updated app and mark success.
    run_as_user /usr/bin/open "$TARGET_APP"
    SUCCEEDED=1

    """#
}

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let expectedSize: Int64
    let progress: @Sendable (Int64, Int64) -> Void

    init(expectedSize: Int64, progress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.expectedSize = expectedSize
        self.progress = progress
    }

    static func allowedURL(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil else { return false }
        return ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(url.host ?? "")
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(Self.allowedURL(request.url) ? request : nil)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesWritten <= expectedSize,
              totalBytesExpectedToWrite <= expectedSize else {
            downloadTask.cancel()
            return
        }
        progress(totalBytesWritten, expectedSize)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {}
}
