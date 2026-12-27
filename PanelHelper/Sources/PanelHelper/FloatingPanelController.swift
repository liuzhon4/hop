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
        setAccessibilityElement(false)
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

private final class InsetListView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        updateColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.035).cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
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
        setAccessibilityElement(false)

        gradientLayer.startPoint = CGPoint(x: 0, y: 1)
        gradientLayer.endPoint = CGPoint(x: 1, y: 0)
        gradientLayer.masksToBounds = true
        gradientLayer.cornerCurve = .continuous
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
        guard self.variant != variant || iconView.image == nil else { return }
        self.variant = variant
        gradientLayer.cornerRadius = variant.cornerRadius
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
        iconView.frame = NSRect(
            x: (bounds.width - side) / 2,
            y: (bounds.height - side) / 2,
            width: side,
            height: side
        )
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

private final class RowIconView: NSView {
    private let imageView = NSImageView()
    var isSelected = false {
        didSet { updateAppearance() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        setAccessibilityElement(false)

        let configuration = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        imageView.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        imageView.imageScaling = .scaleProportionallyDown
        imageView.imageAlignment = .alignCenter
        imageView.setAccessibilityElement(false)
        addSubview(imageView)
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        imageView.frame = NSRect(x: 5, y: 5, width: 14, height: 14)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isSelected {
                layer?.backgroundColor = NSColor.controlAccentColor.cgColor
                imageView.contentTintColor = .white
            } else {
                layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
                imageView.contentTintColor = .secondaryLabelColor
            }
        }
    }
}

private final class CheckMarkView: NSView {
    private let imageView = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true
        setAccessibilityElement(false)

        let configuration = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold)
        imageView.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        imageView.imageScaling = .scaleProportionallyDown
        imageView.imageAlignment = .alignCenter
        imageView.contentTintColor = .white
        imageView.setAccessibilityElement(false)
        addSubview(imageView)
        updateColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        imageView.frame = bounds.insetBy(dx: 3, dy: 3)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        }
    }
}

private final class BadgeView: NSView {
    private let label = NSTextField(labelWithString: "")
    private(set) var text: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true
        setAccessibilityElement(false)

        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .systemOrange
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.setAccessibilityElement(false)
        addSubview(label)
        updateColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setText(_ text: String?) {
        self.text = text
        label.stringValue = text ?? ""
        isHidden = text == nil
        needsLayout = true
    }

    var fittingWidth: CGFloat {
        guard let text, !text.isEmpty else { return 0 }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium)
        ]
        let textWidth = (text as NSString).size(withAttributes: attributes).width
        return ceil(textWidth) + 12
    }

    override func layout() {
        super.layout()
        label.frame = NSRect(
            x: 0,
            y: (bounds.height - 14) / 2,
            width: bounds.width,
            height: 14
        )
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.14).cgColor
        }
    }
}

private final class CountBadgeView: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)

        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.setAccessibilityElement(false)
        addSubview(label)
        updateColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setCount(_ count: Int) {
        label.stringValue = "\(count)"
        setAccessibilityLabel("\(count) 个窗口")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        label.frame = NSRect(x: 0, y: (bounds.height - 14) / 2, width: bounds.width, height: 14)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        }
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

    func configure(kind: PromptStatusKind, text: String) {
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
            label.stringValue = text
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
        imageHugsTitle = true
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
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.12)
            layer?.backgroundColor = background.cgColor
            CATransaction.commit()
        }
    }
}

private final class TargetRowView: NSView {
    static let rowHeight: CGFloat = 40

    private let rowIcon = RowIconView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let badgeView = BadgeView()
    private let checkView = CheckMarkView()
    private let target: ConfirmTarget
    private var hoverArea: NSTrackingArea?
    private var isHovered = false
    var onSelect: (() -> Void)?

    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            rowIcon.isSelected = isSelected
            checkView.isHidden = !isSelected
            updateAccessibility()
            needsLayout = true
            updateAppearance()
        }
    }

    init(target: ConfirmTarget, width: CGFloat) {
        self.target = target
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.rowHeight))
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        toolTip = target.path

        nameLabel.stringValue = target.folderName
        nameLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 1
        nameLabel.usesSingleLineMode = true

        pathLabel.stringValue = (target.path as NSString).abbreviatingWithTildeInPath
        pathLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.maximumNumberOfLines = 1
        pathLabel.usesSingleLineMode = true
        pathLabel.toolTip = target.path

        let badgeText: String?
        switch target.state {
        case .ready:
            badgeText = nil
        case .empty:
            badgeText = "空目录"
        case .alreadyAtTarget:
            badgeText = "当前目录"
        }
        badgeView.setText(badgeText)
        checkView.isHidden = true

        addSubview(rowIcon)
        addSubview(nameLabel)
        addSubview(pathLabel)
        addSubview(badgeView)
        addSubview(checkView)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityEnabled(true)
        updateAccessibility()
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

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
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?()
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onSelect else { return false }
        onSelect()
        return true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        rowIcon.frame = NSRect(x: 8, y: 8, width: 24, height: 24)
        rowIcon.isSelected = isSelected

        var contentRight = width - 8
        if isSelected {
            checkView.isHidden = false
            checkView.frame = NSRect(x: width - 8 - 18, y: 11, width: 18, height: 18)
            badgeView.isHidden = true
            contentRight = checkView.frame.minX - 8
        } else {
            checkView.isHidden = true
            if badgeView.text != nil {
                badgeView.isHidden = false
                let badgeWidth = badgeView.fittingWidth
                badgeView.frame = NSRect(x: width - 8 - badgeWidth, y: 11, width: badgeWidth, height: 18)
                contentRight = badgeView.frame.minX - 8
            } else {
                badgeView.isHidden = true
            }
        }

        let textWidth = max(0, contentRight - 40)
        nameLabel.frame = NSRect(x: 40, y: 5, width: textWidth, height: 16)
        pathLabel.frame = NSRect(x: 40, y: 22, width: textWidth, height: 15)
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.12)
            if isSelected {
                let alpha: CGFloat = isHovered ? 0.12 : 0.10
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(alpha).cgColor
                layer?.borderWidth = 1
                layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.34).cgColor
            } else {
                let alpha: CGFloat = isHovered ? 0.06 : 0.0
                layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(alpha).cgColor
                layer?.borderWidth = 0
                layer?.borderColor = NSColor.clear.cgColor
            }
            CATransaction.commit()
        }
    }

    private func updateAccessibility() {
        var parts = [target.folderName, target.path]
        if isSelected {
            parts.append("已选中")
        }
        switch target.state {
        case .ready:
            break
        case .empty:
            parts.append("空目录")
        case .alreadyAtTarget:
            parts.append("当前目录")
        }
        setAccessibilityLabel(parts.joined(separator: "，"))
        setAccessibilitySelected(isSelected)
    }
}

@MainActor
final class FloatingPanelController {
    let panel: FloatingPanel
    private let contentView: FloatingCardView
    private let iconTile: FolderIconTileView
    private let titleLabel: NSTextField
    private let subtitleLabel: NSTextField
    private let countBadge: CountBadgeView
    private let pathLabel: NSTextField
    private let listContainer: InsetListView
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
    private static let rowHeight: CGFloat = 40
    private static let rowGap: CGFloat = 2
    private static let listPadding: CGFloat = 4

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

        subtitleLabel = NSTextField(labelWithString: "")
        subtitleLabel.font = .systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.usesSingleLineMode = true

        countBadge = CountBadgeView(frame: .zero)

        pathLabel = NSTextField(labelWithString: "")
        pathLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.maximumNumberOfLines = 1
        pathLabel.usesSingleLineMode = true

        listContainer = InsetListView(frame: .zero)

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
        listContentView = FlippedView(frame: .zero)
        listScrollView.documentView = listContentView
        listContainer.addSubview(listScrollView)

        contentView.addSubview(iconTile)
        contentView.addSubview(titleLabel)
        contentView.addSubview(subtitleLabel)
        contentView.addSubview(countBadge)
        contentView.addSubview(pathLabel)
        contentView.addSubview(listContainer)
        contentView.addSubview(divider)
        contentView.addSubview(statusView)
        contentView.addSubview(primaryButton)
        contentView.addSubview(secondaryButton)

        primaryButton.target = self
        primaryButton.action = #selector(yesPressed)
        secondaryButton.target = self
        secondaryButton.action = #selector(noPressed)
        primaryButton.toolTip = "跳转到所选目录"
        secondaryButton.toolTip = "不跳转，关闭提示"

        subtitleLabel.isHidden = true
        countBadge.isHidden = true
        listContainer.isHidden = true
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
            panel.alphaValue = 1
            lastFloatingFrameTopLeft = nil
            lastYesButtonFrameTopLeft = nil
            lastNoButtonFrameTopLeft = nil
            return
        }

        let isMulti = content.targets.count > 1
        let size = isMulti
            ? FloatingLayout.multiSize(targetCount: content.targets.count)
            : FloatingLayout.defaultSize

        titleLabel.stringValue = content.displayTitle
        titleLabel.toolTip = content.displayTitle
        if isMulti {
            titleLabel.setAccessibilityLabel("\(content.displayTitle)，\(content.targets.count) 个窗口")
        } else {
            titleLabel.setAccessibilityLabel("\(content.displayTitle)，路径 \(content.targetPath)")
        }

        primaryButton.isEnabled = content.canConfirm
        secondaryButton.isEnabled = content.canDismiss
        let secondaryTitle = (content.canConfirm || content.isNavigating) ? "不跳转" : "关闭"
        secondaryButton.setButtonTitle(secondaryTitle)

        let statusText: String
        if content.statusKind == .none {
            statusText = isMulti ? "已选中「\(content.targetFolderName)」" : "最近访问"
        } else {
            statusText = content.statusText
        }
        statusView.configure(kind: content.statusKind, text: statusText)

        if isMulti {
            iconTile.setVariant(.small)
            subtitleLabel.stringValue = "Finder 打开了 \(content.targets.count) 个窗口"
            countBadge.setCount(content.targets.count)
            subtitleLabel.isHidden = false
            countBadge.isHidden = false
            listContainer.isHidden = false
            pathLabel.isHidden = true
            layoutMulti(size: size, targetCount: content.targets.count)
            renderRows(for: content)
            if let index = content.targets.firstIndex(where: { $0.path == content.targetPath }),
               rowViews.indices.contains(index) {
                let row = rowViews[index]
                row.scrollToVisible(row.bounds)
            }
        } else {
            iconTile.setVariant(.regular)
            subtitleLabel.isHidden = true
            countBadge.isHidden = true
            listContainer.isHidden = true
            pathLabel.isHidden = false
            pathLabel.stringValue = (content.targetPath as NSString).abbreviatingWithTildeInPath
            pathLabel.toolTip = content.targetPath
            layoutSingle()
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
        let wasVisible = panel.isVisible
        panel.setFrame(targetFrame, display: true)
        contentView.layoutSubtreeIfNeeded()
        if !wasVisible {
            showPanelAnimated()
        } else {
            panel.alphaValue = 1
        }
        lastFloatingFrameTopLeft = FloatingLayout.topLeftFrame(forAppKit: panel.frame, primaryHeight: primaryHeight)
        lastYesButtonFrameTopLeft = topLeftRect(for: primaryButton)
        lastNoButtonFrameTopLeft = topLeftRect(for: secondaryButton)
    }

    private func showPanelAnimated() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            return
        }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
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

    private func layoutMulti(size: CGSize, targetCount: Int) {
        let height = size.height
        let width = size.width
        let visibleRows = min(max(targetCount, 1), Self.maxVisibleRows)
        let listHeight = 8
            + CGFloat(visibleRows) * Self.rowHeight
            + CGFloat(max(0, visibleRows - 1)) * Self.rowGap
        let listTop: CGFloat = 56
        let footerDividerTop = listTop + listHeight + 12
        let footerContentTop = footerDividerTop + 10
        let primaryWidth: CGFloat = 68
        let secondaryWidth: CGFloat = 64

        iconTile.frame = topRect(x: 14, top: 15, width: 30, height: 30, in: height)
        let titleWidth = width - 54 - 14 - 26 - 8
        titleLabel.frame = topRect(x: 54, top: 12, width: titleWidth, height: 18, in: height)
        subtitleLabel.frame = topRect(x: 54, top: 30, width: titleWidth, height: 14, in: height)
        countBadge.frame = topRect(x: width - 14 - 26, top: 21, width: 26, height: 18, in: height)
        listContainer.frame = topRect(x: 14, top: listTop, width: width - 28, height: listHeight, in: height)
        listScrollView.frame = NSRect(
            x: Self.listPadding,
            y: Self.listPadding,
            width: width - 28 - Self.listPadding * 2,
            height: listHeight - Self.listPadding * 2
        )
        divider.frame = topRect(x: 14, top: footerDividerTop, width: width - 28, height: 0.5, in: height)
        statusView.frame = topRect(x: 14, top: footerContentTop + 6, width: 220, height: 16, in: height)
        primaryButton.frame = topRect(
            x: width - 14 - primaryWidth,
            top: footerContentTop,
            width: primaryWidth,
            height: 28,
            in: height
        )
        secondaryButton.frame = topRect(
            x: width - 14 - primaryWidth - 6 - secondaryWidth,
            top: footerContentTop,
            width: secondaryWidth,
            height: 28,
            in: height
        )
    }

    private func renderRows(for content: ConfirmPromptContent) {
        let rowWidth = FloatingLayout.defaultSize.width - 28 - Self.listPadding * 2
        if content.targets != renderedTargets || rowViews.count != content.targets.count {
            renderedTargets = content.targets
            for view in rowViews {
                view.removeFromSuperview()
            }
            rowViews = content.targets.enumerated().map { index, target in
                let row = TargetRowView(target: target, width: rowWidth)
                row.frame = NSRect(
                    x: 0,
                    y: CGFloat(index) * (Self.rowHeight + Self.rowGap),
                    width: rowWidth,
                    height: Self.rowHeight
                )
                row.onSelect = { [weak self] in self?.onSelectTarget(target.path) }
                listContentView.addSubview(row)
                return row
            }
            let contentHeight = CGFloat(content.targets.count) * Self.rowHeight
                + CGFloat(max(0, content.targets.count - 1)) * Self.rowGap
            listContentView.frame = NSRect(x: 0, y: 0, width: rowWidth, height: contentHeight)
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
