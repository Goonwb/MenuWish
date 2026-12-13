import AppKit

/// Native, selectable release notes card. No web view, scripts, or remote images.
@MainActor
final class ReleaseNotesView: NSView {
    private let scrollView = NSScrollView()
    private let textStorage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    private let textContainer = NSTextContainer()
    private let textView: NSTextView
    private var currentNotes = ""
    private var lastLayoutWidth: CGFloat = 0
    private var needsScrollToTop = false

    override init(frame frameRect: NSRect) {
        layoutManager.allowsNonContiguousLayout = false
        textStorage.addLayoutManager(layoutManager)
        textContainer.lineFragmentPadding = 0
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        layoutManager.addTextContainer(textContainer)
        textView = NSTextView(frame: .zero, textContainer: textContainer)
        super.init(frame: frameRect)
        configureViews()
    }

    convenience init(release: ReleaseDetails, isEnglish: Bool) {
        self.init(frame: NSRect(x: 0, y: 0, width: 430, height: 232))
        update(release: release, isEnglish: isEnglish, width: bounds.width)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configureViews() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.masksToBounds = true

        scrollView.frame = bounds
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        textView.isEditable = false
        textView.isSelectable = true
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 14, height: 12)
        textView.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]

        scrollView.documentView = textView
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        refreshAppearanceColors()
    }

    @discardableResult
    func update(release: ReleaseDetails, isEnglish: Bool, width: CGFloat) -> CGFloat {
        if let body = release.notes {
            currentNotes = body.isEmpty
                ? (isEnglish ? "No release notes were provided for this version." : "本次发布未填写更新说明。")
                : body
        } else {
            currentNotes = isEnglish
                ? "Release notes are temporarily unavailable."
                : "暂时无法获取更新说明。"
        }
        needsScrollToTop = true
        return rebuildTextLayout(viewportWidth: width)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearanceColors()
        textView.needsDisplay = true
    }

    override func layout() {
        super.layout()
        let width = scrollView.contentSize.width
        guard width > 40, abs(width - lastLayoutWidth) > 0.5 else { return }
        _ = rebuildTextLayout(viewportWidth: width)
    }

    private func refreshAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.cgColor
            scrollView.backgroundColor = .textBackgroundColor
        }
    }

    private func rebuildTextLayout(viewportWidth: CGFloat) -> CGFloat {
        lastLayoutWidth = viewportWidth

        let contentWidth = max(40, viewportWidth - textView.textContainerInset.width * 2)
        textContainer.containerSize = NSSize(width: contentWidth, height: .greatestFiniteMagnitude)
        textStorage.setAttributedString(Self.formatted(currentNotes, contentWidth: contentWidth))
        layoutManager.ensureLayout(for: textContainer)

        let usedHeight = ceil(layoutManager.usedRect(for: textContainer).height)
        let contentHeight = usedHeight + textView.textContainerInset.height * 2
        let targetHeight = max(scrollView.contentSize.height, contentHeight)
        textView.setFrameSize(NSSize(width: viewportWidth, height: targetHeight))
        if needsScrollToTop {
            scrollView.contentView.scroll(to: .zero)
            needsScrollToTop = false
        }
        scrollView.reflectScrolledClipView(scrollView.contentView)
        return contentHeight
    }

    private static func formatted(_ markdown: String, contentWidth: CGFloat) -> NSAttributedString {
        let output = NSMutableAttributedString()
        // Bound display work; the complete original always remains on the release page.
        let body = String(markdown.prefix(40_000))
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var paragraphBreak = false
        for line in body.components(separatedBy: "\n") {
            var content = line.trimmingCharacters(in: .whitespaces)
            if content.isEmpty {
                paragraphBreak = true
                continue
            }
            // Recognize thematic breaks before list markers or inline Markdown.
            let rule = content.filter { $0 != " " && $0 != "\t" }
            if rule.count >= 3, let marker = rule.first, "-*_".contains(marker),
               rule.allSatisfy({ $0 == marker }) {
                let attachment = NSTextAttachment()
                attachment.attachmentCell = ReleaseNotesSeparatorCell(width: contentWidth)
                let separator = NSMutableAttributedString(attachment: attachment)
                let paragraph = NSMutableParagraphStyle()
                paragraph.paragraphSpacingBefore = output.length == 0 ? 0 : 10
                paragraph.paragraphSpacing = 8
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 1),
                    .paragraphStyle: paragraph
                ]
                separator.addAttributes(attributes, range: NSRange(location: 0, length: separator.length))
                output.append(separator)
                output.append(NSAttributedString(string: "\n", attributes: attributes))
                paragraphBreak = false
                continue
            }
            var heading = false
            var listItem = false
            if let range = content.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                content.removeSubrange(range)
                heading = true
            } else if content.hasPrefix("- ") || content.hasPrefix("* ") {
                content = "•\t" + content.dropFirst(2)
                listItem = true
            }
            let paragraph = NSMutableParagraphStyle()
            // Blank source lines delimit paragraphs; they are not empty rows.
            paragraph.paragraphSpacingBefore = output.length == 0 ? 0 : (heading ? 10 : (paragraphBreak ? 4 : 0))
            paragraph.paragraphSpacing = heading ? 5 : 3
            paragraph.lineSpacing = 2.5
            if listItem {
                paragraph.headIndent = 14
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: 14)]
            }
            paragraphBreak = false
            let font = NSFont.systemFont(ofSize: heading ? 14 : 12.5, weight: heading ? .semibold : .regular)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph
            ]
            if let parsed = try? AttributedString(
                markdown: content,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            ) {
                let rendered = NSMutableAttributedString(string: String(parsed.characters), attributes: attributes)
                for run in parsed.runs {
                    let start = String(parsed[..<run.range.lowerBound].characters).utf16.count
                    let length = String(parsed[run.range].characters).utf16.count
                    let range = NSRange(location: start, length: length)
                    if run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
                        rendered.addAttribute(
                            .font,
                            value: NSFont.systemFont(ofSize: font.pointSize, weight: .semibold),
                            range: range
                        )
                    }
                    if let link = run.link, ["https", "http"].contains(link.scheme?.lowercased() ?? "") {
                        rendered.addAttribute(.link, value: link, range: range)
                    }
                }
                output.append(rendered)
            } else {
                output.append(NSAttributedString(string: content, attributes: attributes))
            }
            output.append(NSAttributedString(string: "\n", attributes: attributes))
        }
        if output.length > 0 {
            output.deleteCharacters(in: NSRange(location: output.length - 1, length: 1))
        }
        if markdown.count > body.count {
            output.append(NSAttributedString(string: "\n…", attributes: [.foregroundColor: NSColor.secondaryLabelColor]))
        }
        return output
    }
}

/// A vector rule uses the current appearance's separator color when drawn.
private final class ReleaseNotesSeparatorCell: NSTextAttachmentCell {
    private let ruleWidth: CGFloat

    init(width: CGFloat) {
        ruleWidth = width
        super.init(textCell: "")
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func cellSize() -> NSSize { NSSize(width: ruleWidth, height: 1) }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        NSColor.separatorColor.setFill()
        NSRect(x: cellFrame.minX, y: cellFrame.midY - 0.5, width: cellFrame.width, height: 1).fill()
    }

    override func wantsToTrackMouse() -> Bool { false }
}
