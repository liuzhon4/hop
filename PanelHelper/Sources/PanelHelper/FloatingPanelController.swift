import AppKit
import PanelHelperCore

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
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
    private let yesButton: FirstMouseButton
    private let noButton: FirstMouseButton
    private let titleLabel: NSTextField
    private let pathLabel: NSTextField
    private let statusLabel: NSTextField
    private let folderIcon: NSImageView
    private let contentView: NSVisualEffectView
    private let listScrollView: NSScrollView
    private let listContentView: FlippedView
    private var rowViews: [TargetRowView] = []
    private var renderedTargets: [ConfirmTarget] = []
    private let onConfirm: () -> Void
    private let onDecline: () -> Void
    private let onSelectTarget: (String) -> Void

    private static let maxVisibleRows = 5
    private static let listFooterHeight: CGFloat = 36
    private static let listHeaderHeight: CGFloat = 46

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

        contentView = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        contentView.material = .popover
        contentView.blendingMode = .behindWindow
        contentView.state = .active
        contentView.wantsLayer = true
        contentView.layer?.cornerRadius = 12
        contentView.layer?.masksToBounds = true
        panel.contentView = contentView

        folderIcon = NSImageView(frame: NSRect(x: 12, y: 49, width: 24, height: 24))
        folderIcon.image = NSImage(named: NSImage.folderName)
        folderIcon.imageScaling = .scaleProportionallyUpOrDown

        titleLabel = NSTextField(labelWithString: ConfirmPromptBuilder.question)
        titleLabel.frame = NSRect(x: 44, y: 54, width: 322, height: 18)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail

        pathLabel = NSTextField(labelWithString: "")
        pathLabel.frame = NSRect(x: 44, y: 33, width: 322, height: 17)
        pathLabel.font = .systemFont(ofSize: 12)
        pathLabel.textColor = .labelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.maximumNumberOfLines = 1

        statusLabel = NSTextField(labelWithString: "")
        statusLabel.frame = NSRect(x: 44, y: 8, width: 188, height: 16)
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.maximumNumberOfLines = 1
        statusLabel.isHidden = true

        listScrollView = NSScrollView(frame: .zero)
        listScrollView.drawsBackground = false
        listScrollView.hasVerticalScroller = true
        listScrollView.autohidesScrollers = true
        listScrollView.scrollerStyle = .overlay
        listScrollView.borderType = .noBorder
        listScrollView.isHidden = true
        listContentView = FlippedView(frame: .zero)
        listScrollView.documentView = listContentView

        yesButton = FirstMouseButton(title: "是", target: nil, action: nil)
        yesButton.frame = NSRect(x: 248, y: 6, width: 56, height: 22)
        yesButton.bezelStyle = .rounded
        yesButton.controlSize = .small
        yesButton.font = .systemFont(ofSize: 12)
        yesButton.toolTip = "跳转到所选目录"

        noButton = FirstMouseButton(title: "否", target: nil, action: nil)
        noButton.frame = NSRect(x: 312, y: 6, width: 56, height: 22)
        noButton.bezelStyle = .rounded
        noButton.controlSize = .small
        noButton.font = .systemFont(ofSize: 12)
        noButton.toolTip = "不跳转，关闭提示"

        contentView.addSubview(folderIcon)
        contentView.addSubview(titleLabel)
        contentView.addSubview(pathLabel)
        contentView.addSubview(listScrollView)
        contentView.addSubview(statusLabel)
        contentView.addSubview(yesButton)
        contentView.addSubview(noButton)
        yesButton.target = self
        yesButton.action = #selector(yesPressed)
        noButton.target = self
        noButton.action = #selector(noPressed)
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

        titleLabel.stringValue = content.question
        statusLabel.stringValue = content.statusText
        statusLabel.isHidden = content.statusText.isEmpty
        yesButton.isEnabled = content.canConfirm
        noButton.isEnabled = content.canDismiss
        noButton.title = content.canConfirm ? "否" : "关闭"

        if isMulti {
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
            layoutSingle()
            pathLabel.isHidden = false
            pathLabel.stringValue = content.targetPath
            pathLabel.toolTip = content.targetPath
            listScrollView.isHidden = true
        }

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
        contentView.frame = NSRect(origin: .zero, size: size)
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        lastFloatingFrameTopLeft = FloatingLayout.topLeftFrame(forAppKit: panel.frame, primaryHeight: primaryHeight)
        lastYesButtonFrameTopLeft = topLeftRect(for: yesButton)
        lastNoButtonFrameTopLeft = topLeftRect(for: noButton)
    }

    private func layoutSingle() {
        folderIcon.frame = NSRect(x: 12, y: 49, width: 24, height: 24)
        titleLabel.frame = NSRect(x: 44, y: 54, width: 322, height: 18)
        pathLabel.frame = NSRect(x: 44, y: 33, width: 322, height: 17)
        statusLabel.frame = NSRect(x: 44, y: 8, width: 188, height: 16)
        yesButton.frame = NSRect(x: 248, y: 6, width: 56, height: 22)
        noButton.frame = NSRect(x: 312, y: 6, width: 56, height: 22)
    }

    private func layoutMulti(size: CGSize) {
        let listHeight = size.height - Self.listHeaderHeight - Self.listFooterHeight
        folderIcon.frame = NSRect(x: 12, y: size.height - 35, width: 24, height: 24)
        titleLabel.frame = NSRect(x: 44, y: size.height - 30, width: 322, height: 18)
        listScrollView.frame = NSRect(x: 6, y: 44, width: size.width - 12, height: listHeight)
        statusLabel.frame = NSRect(x: 44, y: 11, width: 188, height: 16)
        yesButton.frame = NSRect(x: 248, y: 8, width: 56, height: 22)
        noButton.frame = NSRect(x: 312, y: 8, width: 56, height: 22)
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
