import AppKit

/// Unified standard macOS Software Update window handling check, release notes,
/// download, verification, atomic replacement, and automatic relaunch.
@MainActor
final class UpdateWindowController: NSWindowController, NSWindowDelegate {
    private enum Phase {
        case checking
        case upToDate
        case noRelease
        case available(ReleaseDetails)
        case downloading(ReleaseDetails, ReleaseInstaller)
        case verifying(ReleaseDetails, ReleaseInstaller)
        case preparing(ReleaseDetails, ReleaseInstaller)
        case installing(ReleaseDetails, ReleaseInstaller)
        case failed(FailureContext)
    }

    private struct FailureContext {
        let title: String
        let message: String
        let retryAction: RetryAction
        let releasePage: URL?
        let fallbackDMG: (file: URL, installer: ReleaseInstaller)?
    }

    private enum RetryAction {
        case check
        case install(ReleaseDetails, ReleaseInstaller)
    }

    private let currentVersion: String
    private let isEnglish: Bool
    private let onCheckStateChanged: (Bool) -> Void
    private let onClose: () -> Void

    private let iconView = NSImageView()
    private let mainStack = NSStackView()
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")

    private let progressSection = NSStackView()
    private let progressIndicator = NSProgressIndicator()
    private let progressDetailLabel = NSTextField(labelWithString: "")

    private let notesSection = NSStackView()
    private let notesHeaderLabel = NSTextField(labelWithString: "")
    private let releaseNotesView = ReleaseNotesView()

    private let footerView = NSView()
    private let leftButtonsStack = NSStackView()
    private let rightButtonsStack = NSStackView()
    private let releasePageButton = NSButton(title: "", target: nil, action: nil)
    private let fallbackOpenButton = NSButton(title: "", target: nil, action: nil)
    private let secondaryButton = NSButton(title: "", target: nil, action: nil)
    private let primaryButton = NSButton(title: "", target: nil, action: nil)

    private var phase: Phase = .checking
    private var operation: Task<Void, Never>?
    private var activeArchiveURL: URL?
    private var isBusyInstalling = false
    private var hasHandedOffInstall = false
    private var isClosed = false
    private var hasPresentedOnce = false

    init(
        currentVersion: String,
        appIcon: NSImage?,
        isEnglish: Bool,
        onCheckStateChanged: @escaping (Bool) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.currentVersion = currentVersion
        self.isEnglish = isEnglish
        self.onCheckStateChanged = onCheckStateChanged
        self.onClose = onClose

        let window = UpdatePanelWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 148),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)

        window.title = localized("软件更新", "Software Update")
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.appearance = NSApp.appearance
        window.delegate = self

        configureUI(in: window, appIcon: appIcon)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func localized(_ chinese: String, _ english: String) -> String {
        isEnglish ? english : chinese
    }

    var isActivelyChecking: Bool {
        if case .checking = phase { return true }
        return false
    }

    func applyAppearance(_ appearance: NSAppearance?) {
        window?.appearance = appearance
    }

    func presentAndStartCheck() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        beginCheck()
    }

    func bringToFront() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - UI Construction

    private func configureUI(in window: NSWindow, appIcon: NSImage?) {
        let content = NSView(frame: window.contentLayoutRect)
        content.autoresizingMask = [.width, .height]
        window.contentView = content

        iconView.image = appIcon ?? NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = .labelColor
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        subtitleLabel.font = .systemFont(ofSize: 13, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.maximumNumberOfLines = 4
        subtitleLabel.lineBreakMode = .byWordWrapping
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        progressIndicator.style = .bar
        progressIndicator.controlSize = .regular
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false

        progressDetailLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        progressDetailLabel.textColor = .secondaryLabelColor
        progressDetailLabel.lineBreakMode = .byTruncatingTail
        progressDetailLabel.maximumNumberOfLines = 1
        progressDetailLabel.translatesAutoresizingMaskIntoConstraints = false

        progressSection.orientation = .vertical
        progressSection.alignment = .leading
        progressSection.spacing = 6
        progressSection.translatesAutoresizingMaskIntoConstraints = false
        progressSection.addArrangedSubview(progressIndicator)
        progressSection.addArrangedSubview(progressDetailLabel)

        notesHeaderLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        notesHeaderLabel.textColor = .secondaryLabelColor
        notesHeaderLabel.translatesAutoresizingMaskIntoConstraints = false

        notesSection.orientation = .vertical
        notesSection.alignment = .leading
        notesSection.spacing = 6
        notesSection.translatesAutoresizingMaskIntoConstraints = false
        notesSection.addArrangedSubview(notesHeaderLabel)
        notesSection.addArrangedSubview(releaseNotesView)

        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 8
        mainStack.detachesHiddenViews = true
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.addArrangedSubview(titleLabel)
        mainStack.addArrangedSubview(subtitleLabel)
        mainStack.addArrangedSubview(progressSection)
        mainStack.addArrangedSubview(notesSection)

        releasePageButton.isBordered = false
        releasePageButton.font = .systemFont(ofSize: 12.5, weight: .regular)
        releasePageButton.contentTintColor = .linkColor
        releasePageButton.target = self
        releasePageButton.action = #selector(openReleasePageClicked)
        releasePageButton.translatesAutoresizingMaskIntoConstraints = false

        fallbackOpenButton.bezelStyle = .rounded
        fallbackOpenButton.controlSize = .regular
        fallbackOpenButton.target = self
        fallbackOpenButton.action = #selector(openFallbackInstallerClicked)
        fallbackOpenButton.translatesAutoresizingMaskIntoConstraints = false

        secondaryButton.bezelStyle = .rounded
        secondaryButton.controlSize = .regular
        secondaryButton.target = self
        secondaryButton.action = #selector(secondaryActionClicked)
        secondaryButton.translatesAutoresizingMaskIntoConstraints = false

        primaryButton.bezelStyle = .rounded
        primaryButton.controlSize = .regular
        primaryButton.target = self
        primaryButton.action = #selector(primaryActionClicked)
        primaryButton.translatesAutoresizingMaskIntoConstraints = false

        leftButtonsStack.orientation = .horizontal
        leftButtonsStack.alignment = .centerY
        leftButtonsStack.spacing = 10
        leftButtonsStack.detachesHiddenViews = true
        leftButtonsStack.translatesAutoresizingMaskIntoConstraints = false
        leftButtonsStack.addArrangedSubview(releasePageButton)

        rightButtonsStack.orientation = .horizontal
        rightButtonsStack.alignment = .centerY
        rightButtonsStack.spacing = 10
        rightButtonsStack.detachesHiddenViews = true
        rightButtonsStack.translatesAutoresizingMaskIntoConstraints = false
        rightButtonsStack.addArrangedSubview(fallbackOpenButton)
        rightButtonsStack.addArrangedSubview(secondaryButton)
        rightButtonsStack.addArrangedSubview(primaryButton)

        footerView.translatesAutoresizingMaskIntoConstraints = false
        footerView.addSubview(leftButtonsStack)
        footerView.addSubview(rightButtonsStack)

        content.addSubview(iconView)
        content.addSubview(mainStack)
        content.addSubview(footerView)

        let notesPreferredHeight = releaseNotesView.heightAnchor.constraint(equalToConstant: 232)
        notesPreferredHeight.priority = NSLayoutConstraint.Priority(749)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            iconView.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
            iconView.widthAnchor.constraint(equalToConstant: 64),
            iconView.heightAnchor.constraint(equalToConstant: 64),

            mainStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 18),
            mainStack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            mainStack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            mainStack.bottomAnchor.constraint(lessThanOrEqualTo: footerView.topAnchor, constant: -14),

            titleLabel.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            subtitleLabel.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            progressSection.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            progressIndicator.widthAnchor.constraint(equalTo: progressSection.widthAnchor),
            progressDetailLabel.widthAnchor.constraint(equalTo: progressSection.widthAnchor),

            notesSection.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            releaseNotesView.widthAnchor.constraint(equalTo: notesSection.widthAnchor),
            notesPreferredHeight,

            footerView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            footerView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            footerView.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
            footerView.heightAnchor.constraint(equalToConstant: 32),

            leftButtonsStack.leadingAnchor.constraint(equalTo: footerView.leadingAnchor),
            leftButtonsStack.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),

            rightButtonsStack.trailingAnchor.constraint(equalTo: footerView.trailingAnchor),
            rightButtonsStack.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
            leftButtonsStack.trailingAnchor.constraint(lessThanOrEqualTo: rightButtonsStack.leadingAnchor, constant: -12)
        ])

        mainStack.setCustomSpacing(12, after: subtitleLabel)
    }

    // MARK: - State Rendering

    private func transition(to newPhase: Phase, animateResize: Bool = true) {
        phase = newPhase
        let isChecking = isActivelyChecking
        onCheckStateChanged(isChecking)

        switch newPhase {
        case .checking:
            setWindowCloseEnabled(true)
            titleLabel.stringValue = localized("正在检查更新…", "Checking for updates…")
            subtitleLabel.isHidden = true
            progressSection.isHidden = false
            progressIndicator.isIndeterminate = true
            progressIndicator.startAnimation(nil)
            progressDetailLabel.stringValue = localized("正在连接 GitHub Releases…", "Connecting to GitHub Releases…")
            notesSection.isHidden = true

            releasePageButton.isHidden = true
            fallbackOpenButton.isHidden = true
            primaryButton.isHidden = true
            secondaryButton.isHidden = false
            secondaryButton.isEnabled = true
            secondaryButton.title = localized("取消", "Cancel")
            secondaryButton.keyEquivalent = "\u{1b}"
            primaryButton.keyEquivalent = ""

            resizeWindow(to: NSSize(width: 460, height: 148), animate: animateResize)

        case .upToDate:
            setWindowCloseEnabled(true)
            titleLabel.stringValue = localized("已是最新版本！", "You’re up to date!")
            subtitleLabel.isHidden = false
            subtitleLabel.stringValue = localized(
                "MenuWish \(currentVersion) 是目前可用的最新版本。",
                "MenuWish \(currentVersion) is currently the newest version available."
            )
            progressIndicator.stopAnimation(nil)
            progressSection.isHidden = true
            notesSection.isHidden = true

            releasePageButton.isHidden = true
            fallbackOpenButton.isHidden = true
            secondaryButton.isHidden = true
            primaryButton.isHidden = false
            primaryButton.isEnabled = true
            primaryButton.title = localized("好", "OK")
            primaryButton.keyEquivalent = "\r"
            secondaryButton.keyEquivalent = ""

            resizeWindow(to: NSSize(width: 460, height: 148), animate: animateResize)

        case .noRelease:
            setWindowCloseEnabled(true)
            titleLabel.stringValue = localized("暂无可用更新", "No Release Available")
            subtitleLabel.isHidden = false
            subtitleLabel.stringValue = localized(
                "GitHub 上尚无可用的正式发布版本，请稍后再试。",
                "No stable release is available on GitHub yet. Please try again later."
            )
            progressIndicator.stopAnimation(nil)
            progressSection.isHidden = true
            notesSection.isHidden = true

            releasePageButton.isHidden = true
            fallbackOpenButton.isHidden = true
            secondaryButton.isHidden = true
            primaryButton.isHidden = false
            primaryButton.isEnabled = true
            primaryButton.title = localized("好", "OK")
            primaryButton.keyEquivalent = "\r"
            secondaryButton.keyEquivalent = ""

            resizeWindow(to: NSSize(width: 460, height: 150), animate: animateResize)

        case let .available(release):
            setWindowCloseEnabled(true)
            let targetVersion = release.displayVersion
            titleLabel.stringValue = localized(
                "发现新版本 MenuWish！",
                "A new version of MenuWish is available!"
            )
            subtitleLabel.isHidden = false
            if release.installer != nil {
                subtitleLabel.stringValue = localized(
                    "MenuWish \(targetVersion) 现已推出 — 您当前使用的是 \(currentVersion)。是否立即下载并安装？",
                    "MenuWish \(targetVersion) is now available—you have \(currentVersion). Would you like to install it now?"
                )
            } else {
                subtitleLabel.stringValue = localized(
                    "MenuWish \(targetVersion) 现已推出 — 您当前使用的是 \(currentVersion)。",
                    "MenuWish \(targetVersion) is now available—you have \(currentVersion)."
                )
            }
            progressIndicator.stopAnimation(nil)
            progressSection.isHidden = true

            notesHeaderLabel.stringValue = localized("发布说明：", "Release Notes:")
            releaseNotesView.update(release: release, isEnglish: isEnglish)
            notesSection.isHidden = false

            releasePageButton.isHidden = false
            releasePageButton.title = localized("在 GitHub 查看", "View on GitHub")
            fallbackOpenButton.isHidden = true
            secondaryButton.isHidden = false
            secondaryButton.isEnabled = true
            secondaryButton.title = localized("稍后", "Later")
            secondaryButton.keyEquivalent = "\u{1b}"
            primaryButton.isHidden = false
            primaryButton.isEnabled = true
            primaryButton.title = release.installer != nil
                ? localized("安装更新", "Install Update")
                : localized("前往下载", "Download on GitHub")
            primaryButton.keyEquivalent = "\r"

            resizeWindow(to: NSSize(width: 560, height: 446), animate: animateResize)

        case let .downloading(release, _):
            setWindowCloseEnabled(true)
            titleLabel.stringValue = localized(
                "正在更新 MenuWish \(release.displayVersion)…",
                "Updating MenuWish \(release.displayVersion)…"
            )
            subtitleLabel.isHidden = true
            progressSection.isHidden = false
            progressIndicator.isIndeterminate = true
            progressIndicator.doubleValue = 0
            progressIndicator.startAnimation(nil)
            progressDetailLabel.stringValue = localized("正在连接下载服务器…", "Connecting…")
            notesSection.isHidden = true

            releasePageButton.isHidden = true
            fallbackOpenButton.isHidden = true
            primaryButton.isHidden = true
            secondaryButton.isHidden = false
            secondaryButton.isEnabled = true
            secondaryButton.title = localized("取消", "Cancel")
            secondaryButton.keyEquivalent = "\u{1b}"
            primaryButton.keyEquivalent = ""

            resizeWindow(to: NSSize(width: 460, height: 152), animate: animateResize)

        case let .verifying(release, _):
            setWindowCloseEnabled(true)
            titleLabel.stringValue = localized(
                "正在校验 MenuWish \(release.displayVersion)…",
                "Verifying MenuWish \(release.displayVersion)…"
            )
            subtitleLabel.isHidden = true
            progressSection.isHidden = false
            progressIndicator.isIndeterminate = true
            progressIndicator.startAnimation(nil)
            progressDetailLabel.stringValue = localized("正在校验安装包完整性…", "Verifying download integrity…")
            notesSection.isHidden = true

            releasePageButton.isHidden = true
            fallbackOpenButton.isHidden = true
            primaryButton.isHidden = true
            secondaryButton.isHidden = false
            secondaryButton.isEnabled = true
            secondaryButton.title = localized("取消", "Cancel")
            secondaryButton.keyEquivalent = "\u{1b}"
            primaryButton.keyEquivalent = ""

            resizeWindow(to: NSSize(width: 460, height: 152), animate: animateResize)

        case let .preparing(release, _):
            setWindowCloseEnabled(true)
            titleLabel.stringValue = localized(
                "正在准备安装 MenuWish \(release.displayVersion)…",
                "Preparing MenuWish \(release.displayVersion)…"
            )
            subtitleLabel.isHidden = true
            progressSection.isHidden = false
            progressIndicator.isIndeterminate = true
            progressIndicator.startAnimation(nil)
            progressDetailLabel.stringValue = localized("正在解压并验证应用签名…", "Extracting and verifying app bundle…")
            notesSection.isHidden = true

            releasePageButton.isHidden = true
            fallbackOpenButton.isHidden = true
            primaryButton.isHidden = true
            secondaryButton.isHidden = false
            secondaryButton.isEnabled = true
            secondaryButton.title = localized("取消", "Cancel")
            secondaryButton.keyEquivalent = "\u{1b}"
            primaryButton.keyEquivalent = ""

            resizeWindow(to: NSSize(width: 460, height: 152), animate: animateResize)

        case .installing:
            setWindowCloseEnabled(false)
            titleLabel.stringValue = localized("正在安装并重新启动…", "Installing and relaunching…")
            subtitleLabel.isHidden = true
            progressSection.isHidden = false
            progressIndicator.isIndeterminate = true
            progressIndicator.startAnimation(nil)
            progressDetailLabel.stringValue = localized(
                "即将自动替换应用并重新打开 MenuWish…",
                "Replacing app and relaunching MenuWish…"
            )
            notesSection.isHidden = true

            releasePageButton.isHidden = true
            fallbackOpenButton.isHidden = true
            primaryButton.isHidden = true
            secondaryButton.isHidden = false
            secondaryButton.isEnabled = false
            secondaryButton.title = localized("取消", "Cancel")
            secondaryButton.keyEquivalent = ""
            primaryButton.keyEquivalent = ""

            resizeWindow(to: NSSize(width: 460, height: 152), animate: animateResize)

        case let .failed(context):
            setWindowCloseEnabled(true)
            titleLabel.stringValue = context.title
            subtitleLabel.isHidden = false
            subtitleLabel.stringValue = context.message
            progressIndicator.stopAnimation(nil)
            progressSection.isHidden = true
            notesSection.isHidden = true

            releasePageButton.isHidden = context.releasePage == nil
            releasePageButton.title = localized("发布页面", "Release Page")
            fallbackOpenButton.isHidden = context.fallbackDMG == nil
            fallbackOpenButton.title = localized("打开安装包", "Open Installer")
            secondaryButton.isHidden = false
            secondaryButton.isEnabled = true
            secondaryButton.title = localized("关闭", "Close")
            secondaryButton.keyEquivalent = "\u{1b}"
            primaryButton.isHidden = false
            primaryButton.isEnabled = true
            primaryButton.title = localized("重试", "Try Again")
            primaryButton.keyEquivalent = "\r"

            resizeWindow(to: NSSize(width: 480, height: 168), animate: animateResize)
        }
    }

    private func setWindowCloseEnabled(_ enabled: Bool) {
        window?.standardWindowButton(.closeButton)?.isEnabled = enabled
    }

    private func resizeWindow(to contentSize: NSSize, animate: Bool) {
        guard let window else { return }
        let targetFrameSize = window.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize)).size
        let currentFrame = window.frame
        let shouldAnimate = animate && hasPresentedOnce
        hasPresentedOnce = true

        if !shouldAnimate {
            var frame = currentFrame
            frame.origin.x = round(currentFrame.midX - targetFrameSize.width / 2)
            frame.origin.y = round(currentFrame.maxY - targetFrameSize.height)
            frame.size = targetFrameSize
            window.setFrame(frame, display: true, animate: false)
            window.contentView?.layoutSubtreeIfNeeded()
            return
        }

        var targetFrame = NSRect(
            x: round(currentFrame.midX - targetFrameSize.width / 2),
            y: round(currentFrame.maxY - targetFrameSize.height),
            width: targetFrameSize.width,
            height: targetFrameSize.height
        )
        if let visible = window.screen?.visibleFrame {
            targetFrame.origin.x = min(max(targetFrame.origin.x, visible.minX + 16), visible.maxX - targetFrame.width - 16)
            targetFrame.origin.y = min(max(targetFrame.origin.y, visible.minY + 16), visible.maxY - targetFrame.height - 16)
        }
        window.setFrame(targetFrame, display: true, animate: true)
    }

    // MARK: - Update Flow Operations

    private func beginCheck() {
        operation?.cancel()
        discardActiveArchive()
        transition(to: .checking, animateResize: true)

        let version = currentVersion
        operation = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await UpdateChecker.checkLatestRelease(currentVersion: version)
                guard !Task.isCancelled, !self.isClosed else { return }
                switch result {
                case let .available(release):
                    self.transition(to: .available(release))
                case .upToDate:
                    self.transition(to: .upToDate)
                case .noRelease:
                    self.transition(to: .noRelease)
                }
            } catch is CancellationError {
                return
            } catch UpdateCheckError.httpStatus(let code) {
                guard !Task.isCancelled, !self.isClosed else { return }
                let message = [403, 429].contains(code)
                    ? self.localized("GitHub 暂时限制了请求，请稍后再试。", "GitHub is limiting requests. Please try again later.")
                    : self.localized("GitHub 返回状态码 \(code)，请稍后再试。", "GitHub returned status \(code). Please try again later.")
                self.transition(to: .failed(FailureContext(
                    title: self.localized("检查更新失败", "Unable to Check for Updates"),
                    message: message,
                    retryAction: .check,
                    releasePage: UpdateChecker.repositoryURL.appendingPathComponent("releases"),
                    fallbackDMG: nil
                )))
            } catch UpdateCheckError.invalidRelease, UpdateCheckError.invalidResponse {
                guard !Task.isCancelled, !self.isClosed else { return }
                self.transition(to: .failed(FailureContext(
                    title: self.localized("检查更新失败", "Unable to Check for Updates"),
                    message: self.localized("无法读取有效的版本信息，请稍后再试。", "Unable to read valid release information. Please try again later."),
                    retryAction: .check,
                    releasePage: UpdateChecker.repositoryURL.appendingPathComponent("releases"),
                    fallbackDMG: nil
                )))
            } catch {
                guard !Task.isCancelled, !self.isClosed else { return }
                let message = self.friendlyNetworkMessage(for: error, defaultChinese: "无法连接 GitHub，请检查网络后重试。", defaultEnglish: "Unable to connect to GitHub. Check your network and try again.")
                self.transition(to: .failed(FailureContext(
                    title: self.localized("检查更新失败", "Unable to Check for Updates"),
                    message: message,
                    retryAction: .check,
                    releasePage: UpdateChecker.repositoryURL.appendingPathComponent("releases"),
                    fallbackDMG: nil
                )))
            }
            self.operation = nil
        }
    }

    private func beginAutomaticInstall(release: ReleaseDetails, installer: ReleaseInstaller) {
        operation?.cancel()
        discardActiveArchive()
        transition(to: .downloading(release, installer))

        let bundleURL = Bundle.main.bundleURL
        operation = Task { [weak self] in
            guard let self else { return }
            do {
                let archiveURL = try await UpdateDownload.download(installer) { [weak self] received, total in
                    Task { @MainActor [weak self] in
                        guard let self, !self.isClosed else { return }
                        guard case .downloading = self.phase else { return }
                        if received >= total {
                            self.transition(to: .verifying(release, installer), animateResize: false)
                        } else {
                            self.progressIndicator.isIndeterminate = false
                            self.progressIndicator.doubleValue = Double(received) / Double(total)
                            let receivedText = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
                            let totalText = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                            let percent = Int((Double(received) / Double(total) * 100).rounded(.down))
                            self.progressDetailLabel.stringValue = "\(receivedText) / \(totalText) · \(percent)%"
                        }
                    }
                }
                guard !Task.isCancelled, !self.isClosed else {
                    UpdateDownload.discard(archiveURL)
                    return
                }
                self.activeArchiveURL = archiveURL

                self.transition(to: .preparing(release, installer), animateResize: false)
                let prepared = try await UpdateDownload.prepareUpdate(
                    archiveURL: archiveURL,
                    installer: installer,
                    expectedVersion: release.version,
                    currentBundleURL: bundleURL
                )
                guard !Task.isCancelled, !self.isClosed else {
                    self.discardActiveArchive()
                    return
                }

                self.isBusyInstalling = true
                self.transition(to: .installing(release, installer), animateResize: false)
                if prepared.target.requiresElevation {
                    self.progressDetailLabel.stringValue = self.localized(
                        "请在系统弹窗中验证管理员权限以完成安装…",
                        "Authenticate as an administrator to finish installing…"
                    )
                } else if prepared.target.isRelocatingToApplications {
                    self.progressDetailLabel.stringValue = self.localized(
                        "正在安装到「应用程序」并重新打开 MenuWish…",
                        "Installing to Applications and relaunching MenuWish…"
                    )
                }

                try await UpdateDownload.launchInstallerAndPrepareQuit(for: prepared)
                self.hasHandedOffInstall = true

                // Allow the installing status to paint before handing over to the detached updater.
                try? await Task.sleep(nanoseconds: 150_000_000)
                NSApp.terminate(nil)
            } catch is CancellationError {
                self.isBusyInstalling = false
                self.discardActiveArchive()
            } catch {
                self.isBusyInstalling = false
                guard !Task.isCancelled, !self.isClosed else {
                    self.discardActiveArchive()
                    return
                }
                self.handleInstallError(error, release: release, installer: installer)
            }
            self.operation = nil
        }
    }

    private func handleInstallError(_ error: Error, release: ReleaseDetails, installer: ReleaseInstaller) {
        let fallbackDMG: (file: URL, installer: ReleaseInstaller)?
        if installer.kind == .dmg, let archiveURL = activeArchiveURL,
           FileManager.default.fileExists(atPath: archiveURL.path) {
            fallbackDMG = (archiveURL, installer)
        } else {
            discardActiveArchive()
            fallbackDMG = nil
        }

        let title: String
        let message: String
        if let downloadError = error as? UpdateDownloadError {
            switch downloadError {
            case .authorizationCanceled:
                title = localized("已取消管理员授权", "Administrator Authorization Canceled")
                message = localized(
                    "更新需要写入「应用程序」目录的权限。您可以重试，或前往发布页面手动安装。",
                    "Administrator permission is required to replace the app. You can retry or install manually."
                )
            case .invalidResponse, .invalidSize, .invalidChecksum:
                title = localized("下载更新失败", "Update Download Failed")
                message = localized(
                    "安装包校验未通过，请重试或前往发布页面下载。",
                    "The downloaded update could not be verified. Please retry or download from GitHub."
                )
            case .cannotMount, .cannotExtract, .invalidAppBundle, .invalidCodeSignature:
                title = localized("安装包验证失败", "Update Verification Failed")
                message = localized(
                    "无法解压或验证新版应用包，请重试或前往发布页面下载。",
                    "Unable to extract or verify the new app bundle. Please retry or visit the release page."
                )
            case .installFailed:
                title = localized("自动安装失败", "Automatic Installation Failed")
                message = localized(
                    "无法自动替换当前应用，您可以重试或使用手动安装。",
                    "Unable to replace the app automatically. Please retry or install manually."
                )
            }
        } else {
            title = localized("下载更新失败", "Update Download Failed")
            message = friendlyNetworkMessage(
                for: error,
                defaultChinese: "下载失败，请检查网络后重试或前往发布页面。",
                defaultEnglish: "Download failed. Check your network and retry, or visit the release page."
            )
        }

        transition(to: .failed(FailureContext(
            title: title,
            message: message,
            retryAction: .install(release, installer),
            releasePage: release.page,
            fallbackDMG: fallbackDMG
        )))
    }

    private func friendlyNetworkMessage(for error: Error, defaultChinese: String, defaultEnglish: String) -> String {
        if let urlError = error as? URLError {
            if urlError.code == .timedOut {
                return localized("连接超时，请稍后重试。", "Connection timed out. Please try again.")
            }
            if urlError.code == .notConnectedToInternet || urlError.code == .networkConnectionLost {
                return localized("网络连接已断开，请检查网络后重试。", "No internet connection. Check your network and try again.")
            }
        }
        return localized(defaultChinese, defaultEnglish)
    }

    private func discardActiveArchive() {
        if let archiveURL = activeArchiveURL {
            UpdateDownload.discard(archiveURL)
            activeArchiveURL = nil
        }
    }

    // MARK: - Button Actions

    @objc private func primaryActionClicked() {
        switch phase {
        case .upToDate, .noRelease:
            window?.performClose(nil)
        case let .available(release):
            if let installer = release.installer {
                beginAutomaticInstall(release: release, installer: installer)
            } else {
                NSWorkspace.shared.open(release.page)
                window?.performClose(nil)
            }
        case let .failed(context):
            switch context.retryAction {
            case .check:
                beginCheck()
            case let .install(release, installer):
                beginAutomaticInstall(release: release, installer: installer)
            }
        default:
            break
        }
    }

    @objc private func secondaryActionClicked() {
        guard !isBusyInstalling else { return }
        window?.performClose(nil)
    }

    @objc private func openReleasePageClicked() {
        switch phase {
        case let .available(release):
            NSWorkspace.shared.open(release.page)
        case let .failed(context):
            if let page = context.releasePage {
                NSWorkspace.shared.open(page)
            }
        default:
            break
        }
    }

    @objc private func openFallbackInstallerClicked() {
        guard case let .failed(context) = phase,
              let fallback = context.fallbackDMG,
              operation == nil else { return }

        isBusyInstalling = true
        setWindowCloseEnabled(false)
        fallbackOpenButton.isEnabled = false
        primaryButton.isEnabled = false
        secondaryButton.isEnabled = false

        operation = Task { [weak self] in
            guard let self else { return }
            do {
                let volume = try await UpdateDownload.mount(fallback.file, installer: fallback.installer)
                guard NSWorkspace.shared.open(volume) else { throw UpdateDownloadError.cannotMount }
                self.hasHandedOffInstall = true
                NSApp.terminate(nil)
            } catch {
                self.isBusyInstalling = false
                self.setWindowCloseEnabled(true)
                self.fallbackOpenButton.isEnabled = true
                self.primaryButton.isEnabled = true
                self.secondaryButton.isEnabled = true
            }
            self.operation = nil
        }
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        !isBusyInstalling
    }

    func windowWillClose(_ notification: Notification) {
        isClosed = true
        operation?.cancel()
        operation = nil
        onCheckStateChanged(false)
        if !hasHandedOffInstall {
            discardActiveArchive()
        }
        onClose()
    }
}

@MainActor
private final class UpdatePanelWindow: NSWindow {
    override func keyDown(with event: NSEvent) {
        // Handle Escape consistently across states when closing is permitted.
        if event.keyCode == 53, delegate?.windowShouldClose?(self) != false {
            performClose(nil)
            return
        }
        super.keyDown(with: event)
    }
}
