import AppKit
import PanelHelperCore

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class FloatingCardView: NSVisualEffectView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        updateBorder()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    private func updateBorder() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        }
    }
}

private final class SeparatorView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        updateColor()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    private func updateColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        }
    }
}

private final class FolderIconTileView: NSView {
    enum Variant {
        case regular
        case small
        case mini

        var size: CGFloat {
            switch self {
            case .regular: return 36
            case .small: return 30
            case .mini: return 24
            }
        }

        var cornerRadius: CGFloat {
            switch self {
            case .regular: return 10
            case .small: return 8
            case .mini: return 6
            }
        }

        var symbolPointSize: CGFloat {
            switch self {
            case .regular: return 15
            case .small: return 13
            case .mini: return 10.5
            }
        }

        var iconSide: CGFloat {
            switch self {
            case .regular: return 20
            case .small: return 17
            case .mini: return 14
            }
        }
    }

    private let gradientLayer = CAGradientLayer()
    private let iconView = NSImageView()
    private var variant: Variant = .regular

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 3
        layer?.shadowOffset = CGSize(width: 0, height: -1)

        gradientLayer.startPoint = CGPoint(x: 0, y: 1)
        gradientLayer.endPoint = CGPoint(x: 1, y: 0)
        gradientLayer.masksToBounds = true
        layer?.addSublayer(gradientLayer)

        iconView.imageScaling = .scaleProportionallyDown
        iconView.imageAlignment = .alignCenter
        iconView.contentTintColor = NSColor(srgbRed: 0.36, green: 0.21, blue: 0.0, alpha: 1)
        iconView.setAccessibilityElement(false)
        addSubview(iconView)
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setVariant(_ variant: Variant) {
        self.variant = variant
        gradientLayer.cornerRadius = variant.cornerRadius
        gradientLayer.cornerCurve = .continuous
        let configuration = NSImage.SymbolConfiguration(pointSize: variant.symbolPointSize, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        updateShadowPath()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        gradientLayer.frame = bounds
        let side = variant.iconSide
        let x = (bounds.width - side) / 2
        let y = (bounds.height - side) / 2
        iconView.frame = NSRect(x: x, y: y, width: side, height: side)
        updateShadowPath()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            gradientLayer.colors = [NSColor.systemYellow.cgColor, NSColor.systemOrange.cgColor]
        }
        updateShadowPath()
    }

    private func updateShadowPath() {
        let radius = variant.cornerRadius
        layer?.shadowPath = CGPath(
            roundedRect: bounds,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )
    }
}

private final class PromptStatusView: NSView {
    private let iconView = NSImageView()
    private let spinner = NSProgressIndicator()
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.imageAlignment = .alignCenter
        iconView.setAccessibilityElement(false)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.isDisplayedWhenStopped = false
        spinner.setAccessibilityElement(false)

        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = true

        addSubview(iconView)
        addSubview(spinner)
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(kind: PromptStatusKind, text: String, isMulti: Bool) {
        let symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        switch kind {
        case .progress:
            iconView.isHidden = true
            spinner.isHidden = false
            spinner.startAnimation(nil)
            label.stringValue = text.isEmpty ? "跳转中…" : text
            label.textColor = .controlAccentColor
        case .warning:
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            iconView.isHidden = false
            iconView.image = NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(symbolConfiguration)
            iconView.contentTintColor = .systemOrange
            label.stringValue = text
            label.textColor = .systemOrange
        case .error:
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            iconView.isHidden = false
            iconView.image = NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(symbolConfiguration)
            iconView.contentTintColor = .systemRed
            label.stringValue = text
            label.textColor = .systemRed
        case .none:
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            iconView.isHidden = false
            iconView.image = NSImage(systemSymbolName: "clock", accessibilityDescription: nil)?
                .withSymbolConfiguration(symbolConfiguration)
            iconView.contentTintColor = .secondaryLabelColor
            label.stringValue = isMulti ? text : (text.isEmpty ? "最近访问" : text)
            label.textColor = .secondaryLabelColor
        }
        toolTip = label.stringValue.isEmpty ? nil : label.stringValue
        setAccessibilityLabel(label.stringValue)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let iconSize: CGFloat = 13
        let spinnerSize: CGFloat = 12
        iconView.frame = NSRect(
            x: 0,
            y: (bounds.height - iconSize) / 2,
            width: iconSize,
            height: iconSize
        )
        spinner.frame = NSRect(
            x: 0,
            y: (bounds.height - spinnerSize) / 2,
            width: spinnerSize,
            height: spinnerSize
        )
        let leading: CGFloat = iconView.isHidden ? 16 : 18
        label.frame = NSRect(
            x: leading,
            y: (bounds.height - 16) / 2,
            width: max(0, bounds.width - leading),
            height: 16
        )
    }
}

private final class FloatingPillButton: NSButton {
    enum Style {
        case primary
        case ghost
    }

    private let style: Style
    private let symbolName: String?
    private var displayTitle: String
    private var isHovered = false
    private var isPressed = false
    private var hoverArea: NSTrackingArea?

    init(title: String, symbolName: String?, style: Style, target: AnyObject?, action: Selector?) {
        self.style = style
        self.symbolName = symbolName
        self.displayTitle = title
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        imagePosition = symbolName == nil ? .noImage : .imageTrailing
        imageScaling = .scaleProportionallyDown
        if let symbolName {
            let configuration = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
            image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
        }
        setButtonTitle(title)
        refreshStyle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isEnabled: Bool {
        didSet { refreshStyle() }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea {
            removeTrackingArea(hoverArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshStyle()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        refreshStyle()
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        isPressed = flag
        refreshStyle()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshStyle()
    }

    func setButtonTitle(_ title: String) {
        displayTitle = title
        self.title = title
        setAccessibilityLabel(title)
        refreshStyle()
    }

    private func refreshStyle() {
        let foreground: NSColor
        let background: NSColor

        if isEnabled {
            switch style {
            case .primary:
                foreground = .white
                if isPressed {
                    background = NSColor.controlAccentColor.blended(withFraction: 0.2, of: .black) ?? .controlAccentColor
                } else if isHovered {
                    background = NSColor.controlAccentColor.blended(withFraction: 0.12, of: .black) ?? .controlAccentColor
                } else {
                    background = .controlAccentColor
                }
            case .ghost:
                foreground = NSColor.labelColor.withAlphaComponent(0.86)
                let alpha: CGFloat = isPressed ? 0.12 : (isHovered ? 0.085 : 0.055)
                background = NSColor.labelColor.withAlphaComponent(alpha)
            }
        } else {
            switch style {
            case .primary:
                foreground = .secondaryLabelColor
                background = NSColor.labelColor.withAlphaComponent(0.06)
            case .ghost:
                foreground = NSColor.secondaryLabelColor.withAlphaComponent(0.5)
                background = NSColor.labelColor.withAlphaComponent(0.03)
            }
        }

        contentTintColor = foreground
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: foreground
        ]
        attributedTitle = NSAttributedString(string: displayTitle, attributes: attributes)

        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = background.cgColor
        }
    }
}

private final class TargetRowView: NSView {
    static let rowHeight: CGFloat = 38

    private let folderIcon = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")
    var onSelect: (() -> Void)?
    var isSelected = false {
        didSet { if isSelected != oldValue { needsDisplay = true } }
    }

    init(target: ConfirmTarget, width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.rowHeight))
        toolTip = target.path

        folderIcon.frame = NSRect(x: 8, y: 11, width: 16, height: 16)
        folderIcon.image = NSImage(named: NSImage.folderName)
        folderIcon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(folderIcon)

        let badgeText: String?
        switch target.state {
        case .ready: badgeText = nil
        case .empty: badgeText = "空目录"
        case .alreadyAtTarget: badgeText = "当前目录"
        }
        let badgeWidth: CGFloat = badgeText == nil ? 0 : 58
        let textWidth = width - 30 - 10 - badgeWidth

        nameLabel.frame = NSRect(x: 30, y: 3, width: textWidth, height: 17)
        nameLabel.stringValue = target.folderName
        nameLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingTail
        addSubview(nameLabel)

        pathLabel.frame = NSRect(x: 30, y: 20, width: textWidth, height: 15)
        pathLabel.stringValue = target.path
        pathLabel.font = .systemFont(ofSize: 10.5)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.maximumNumberOfLines = 1
        addSubview(pathLabel)

        if let badgeText {
            badgeLabel.frame = NSRect(x: width - badgeWidth - 8, y: 12, width: badgeWidth, height: 14)
            badgeLabel.stringValue = badgeText
            badgeLabel.font = .systemFont(ofSize: 10)
            badgeLabel.textColor = .secondaryLabelColor
            badgeLabel.alignment = .right
            addSubview(badgeLabel)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onSelect?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isSelected else { return }
        let rect = bounds.insetBy(dx: 4, dy: 2)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
        path.fill()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

@MainActor
final class FloatingPanelController {
    let panel: FloatingPanel
    private let contentView: FloatingCardView
    private let iconTile: FolderIconTileView
    private let titleLabel: NSTextField
    private let pathLabel: NSTextField
    private let divider: SeparatorView
    private let statusView: PromptStatusView
    private let primaryButton: FloatingPillButton
    private let secondaryButton: FloatingPillButton
    private let listScrollView: NSScrollView
    private let listContentView: FlippedView
    private var rowViews: [TargetRowView] = []
    private var renderedTargets: [ConfirmTarget] = []
    private let onConfirm: () -> Void
    private let onDecline: () -> Void
    private let onSelectTarget: (String) -> Void

    private static let maxVisibleRows = 5
    private static let listHeaderHeight: CGFloat = 46
    private static let listFooterHeight: CGFloat = 36

    private(set) var currentContent: ConfirmPromptContent?
    private(set) var lastFloatingFrameTopLeft: CGRect?
    private(set) var lastYesButtonFrameTopLeft: CGRect?
    private(set) var lastNoButtonFrameTopLeft: CGRect?

    init(
        onConfirm: @escaping () -> Void,
        onDecline: @escaping () -> Void,
        onSelectTarget: @escaping (String) -> Void
    ) {
        self.onConfirm = onConfirm
        self.onDecline = onDecline
        self.onSelectTarget = onSelectTarget
        let size = FloatingLayout.defaultSize
        panel = FloatingPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = false

        contentView = FloatingCardView(frame: NSRect(origin: .zero, size: size))
        panel.contentView = contentView

        iconTile = FolderIconTileView(frame: .zero)

        titleLabel = NSTextField(labelWithString: "")
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.usesSingleLineMode = true

        pathLabel = NSTextField(labelWithString: "")
        pathLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.maximumNumberOfLines = 1
        pathLabel.usesSingleLineMode = true

        divider = SeparatorView(frame: .zero)
        statusView = PromptStatusView(frame: .zero)

        primaryButton = FloatingPillButton(
            title: "跳转",
            symbolName: "arrow.right",
            style: .primary,
            target: nil,
            action: nil
        )
        secondaryButton = FloatingPillButton(
            title: "不跳转",
            symbolName: nil,
            style: .ghost,
            target: nil,
            action: nil
        )

        listScrollView = NSScrollView(frame: .zero)
        listScrollView.drawsBackground = false
        listScrollView.hasVerticalScroller = true
        listScrollView.autohidesScrollers = true
        listScrollView.scrollerStyle = .overlay
        listScrollView.borderType = .noBorder
        listScrollView.isHidden = true
        listContentView = FlippedView(frame: .zero)
        listScrollView.documentView = listContentView

        contentView.addSubview(iconTile)
        contentView.addSubview(titleLabel)
        contentView.addSubview(pathLabel)
        contentView.addSubview(divider)
        contentView.addSubview(statusView)
        contentView.addSubview(listScrollView)
        contentView.addSubview(primaryButton)
        contentView.addSubview(secondaryButton)

        primaryButton.target = self
        primaryButton.action = #selector(yesPressed)
        secondaryButton.target = self
        secondaryButton.action = #selector(noPressed)
        primaryButton.toolTip = "跳转到所选目录"
        secondaryButton.toolTip = "不跳转，关闭提示"

        layoutSingle()
    }

    @objc private func yesPressed() {
        onConfirm()
    }

    @objc private func noPressed() {
        onDecline()
    }

    private var primaryHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 900
    }

    func update(_ content: ConfirmPromptContent) {
        currentContent = content
        guard content.visible, let panelFrame = content.panelFrameTopLeft else {
            panel.orderOut(nil)
            lastFloatingFrameTopLeft = nil
            lastYesButtonFrameTopLeft = nil
            lastNoButtonFrameTopLeft = nil
            return
        }
        let isMulti = content.targets.count > 1
        let size: CGSize
        if isMulti {
            let visibleRows = min(content.targets.count, Self.maxVisibleRows)
            size = CGSize(
                width: FloatingLayout.defaultSize.width,
                height: Self.listHeaderHeight + Self.listFooterHeight + CGFloat(visibleRows) * TargetRowView.rowHeight
            )
        } else {
            size = FloatingLayout.defaultSize
        }

        titleLabel.stringValue = content.displayTitle
        titleLabel.toolTip = content.displayTitle
        primaryButton.isEnabled = content.canConfirm
        secondaryButton.isEnabled = content.canDismiss
        secondaryButton.setButtonTitle(content.canConfirm ? "不跳转" : "关闭")
        statusView.configure(kind: content.statusKind, text: content.statusText, isMulti: isMulti)

        if isMulti {
            iconTile.setVariant(.small)
            layoutMulti(size: size)
            pathLabel.isHidden = true
            listScrollView.isHidden = false
            renderRows(for: content)
            if let index = content.targets.firstIndex(where: { $0.path == content.targetPath }),
               rowViews.indices.contains(index) {
                let row = rowViews[index]
                row.scrollToVisible(row.bounds)
            }
        } else {
            iconTile.setVariant(.regular)
            layoutSingle()
            pathLabel.isHidden = false
            pathLabel.stringValue = (content.targetPath as NSString).abbreviatingWithTildeInPath
            pathLabel.toolTip = content.targetPath
            listScrollView.isHidden = true
        }

        contentView.frame = NSRect(origin: .zero, size: size)
        let screens = NSScreen.screens
        let screenFrames = screens.map(\.frame)
        let visibleFrames = screens.map(\.visibleFrame)
        let targetFrame = FloatingLayout.place(
            panelTopLeftFrame: panelFrame,
            floatingSize: size,
            primaryHeight: primaryHeight,
            screenFrames: screenFrames,
            visibleFrames: visibleFrames
        )
        panel.setFrame(targetFrame, display: true)
        contentView.layoutSubtreeIfNeeded()
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        lastFloatingFrameTopLeft = FloatingLayout.topLeftFrame(forAppKit: panel.frame, primaryHeight: primaryHeight)
        lastYesButtonFrameTopLeft = topLeftRect(for: primaryButton)
        lastNoButtonFrameTopLeft = topLeftRect(for: secondaryButton)
    }

    private func topRect(x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat, in containerHeight: CGFloat) -> NSRect {
        NSRect(x: x, y: containerHeight - top - height, width: width, height: height)
    }

    private func layoutSingle() {
        let height = FloatingLayout.defaultSize.height
        let width = FloatingLayout.defaultSize.width
        let primaryWidth: CGFloat = 68
        let secondaryWidth: CGFloat = 64
        iconTile.frame = topRect(x: 14, top: 14, width: 36, height: 36, in: height)
        titleLabel.frame = topRect(x: 61, top: 13, width: width - 61 - 14, height: 19, in: height)
        pathLabel.frame = topRect(x: 61, top: 34, width: width - 61 - 14, height: 16, in: height)
        divider.frame = topRect(x: 14, top: 63, width: width - 28, height: 0.5, in: height)
        statusView.frame = topRect(x: 14, top: 70, width: 214, height: 16, in: height)
        let primaryX = width - 14 - primaryWidth
        let buttonTop: CGFloat = 64
        primaryButton.frame = topRect(x: primaryX, top: buttonTop, width: primaryWidth, height: 28, in: height)
        secondaryButton.frame = topRect(x: primaryX - 6 - secondaryWidth, top: buttonTop, width: secondaryWidth, height: 28, in: height)
    }

    private func layoutMulti(size: CGSize) {
        let height = size.height
        let width = size.width
        let primaryWidth: CGFloat = 68
        let secondaryWidth: CGFloat = 64
        iconTile.frame = topRect(x: 12, top: 10, width: 30, height: 30, in: height)
        titleLabel.frame = topRect(x: 50, top: 14, width: width - 64, height: 19, in: height)
        listScrollView.frame = topRect(
            x: 6,
            top: Self.listHeaderHeight,
            width: width - 12,
            height: max(0, height - Self.listHeaderHeight - Self.listFooterHeight),
            in: height
        )
        divider.frame = topRect(x: 14, top: height - 38, width: width - 28, height: 0.5, in: height)
        statusView.frame = topRect(x: 14, top: height - 30, width: 210, height: 16, in: height)
        let primaryX = width - 14 - primaryWidth
        let buttonTop = height - 4 - 28
        primaryButton.frame = topRect(x: primaryX, top: buttonTop, width: primaryWidth, height: 28, in: height)
        secondaryButton.frame = topRect(x: primaryX - 6 - secondaryWidth, top: buttonTop, width: secondaryWidth, height: 28, in: height)
    }

    private func renderRows(for content: ConfirmPromptContent) {
        let rowWidth = FloatingLayout.defaultSize.width - 12
        if content.targets != renderedTargets || rowViews.count != content.targets.count {
            renderedTargets = content.targets
            for view in rowViews {
                view.removeFromSuperview()
            }
            rowViews = content.targets.enumerated().map { index, target in
                let row = TargetRowView(target: target, width: rowWidth)
                row.frame = NSRect(
                    x: 0,
                    y: CGFloat(index) * TargetRowView.rowHeight,
                    width: rowWidth,
                    height: TargetRowView.rowHeight
                )
                row.onSelect = { [weak self] in self?.onSelectTarget(target.path) }
                listContentView.addSubview(row)
                return row
            }
            listContentView.frame = NSRect(
                x: 0,
                y: 0,
                width: rowWidth,
                height: CGFloat(content.targets.count) * TargetRowView.rowHeight
            )
        }
        for (index, row) in rowViews.enumerated() {
            row.isSelected = content.targets.indices.contains(index)
                && content.targets[index].path == content.targetPath
        }
        listScrollView.hasVerticalScroller = content.targets.count > Self.maxVisibleRows
    }

    private func topLeftRect(for view: NSView) -> CGRect? {
        guard view.window === panel else { return nil }
        let inWindow = view.convert(view.bounds, to: nil)
        let onScreen = panel.convertToScreen(inWindow)
        return FloatingLayout.topLeftFrame(forAppKit: onScreen, primaryHeight: primaryHeight)
    }
}
