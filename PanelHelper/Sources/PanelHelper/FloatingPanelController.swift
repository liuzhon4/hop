import AppKit
import PanelHelperCore

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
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
    private let onConfirm: () -> Void
    private let onDecline: () -> Void

    private(set) var currentContent: ConfirmPromptContent?
    private(set) var lastFloatingFrameTopLeft: CGRect?
    private(set) var lastYesButtonFrameTopLeft: CGRect?
    private(set) var lastNoButtonFrameTopLeft: CGRect?

    init(onConfirm: @escaping () -> Void, onDecline: @escaping () -> Void) {
        self.onConfirm = onConfirm
        self.onDecline = onDecline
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

        let content = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        content.material = .popover
        content.blendingMode = .behindWindow
        content.state = .active
        content.wantsLayer = true
        content.layer?.cornerRadius = 12
        content.layer?.masksToBounds = true
        panel.contentView = content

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

        yesButton = FirstMouseButton(title: "是", target: nil, action: nil)
        yesButton.frame = NSRect(x: 248, y: 6, width: 56, height: 22)
        yesButton.bezelStyle = .rounded
        yesButton.controlSize = .small
        yesButton.font = .systemFont(ofSize: 12)
        yesButton.toolTip = "跳转到最近访问的目录"

        noButton = FirstMouseButton(title: "否", target: nil, action: nil)
        noButton.frame = NSRect(x: 312, y: 6, width: 56, height: 22)
        noButton.bezelStyle = .rounded
        noButton.controlSize = .small
        noButton.font = .systemFont(ofSize: 12)
        noButton.toolTip = "不跳转，关闭提示"

        content.addSubview(folderIcon)
        content.addSubview(titleLabel)
        content.addSubview(pathLabel)
        content.addSubview(statusLabel)
        content.addSubview(yesButton)
        content.addSubview(noButton)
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
        titleLabel.stringValue = content.question
        pathLabel.stringValue = content.targetPath
        pathLabel.toolTip = content.targetPath
        statusLabel.stringValue = content.statusText
        statusLabel.isHidden = content.statusText.isEmpty
        yesButton.isEnabled = content.canConfirm
        noButton.isEnabled = content.canDismiss
        noButton.title = content.canConfirm ? "否" : "关闭"

        let screens = NSScreen.screens
        let screenFrames = screens.map(\.frame)
        let visibleFrames = screens.map(\.visibleFrame)
        let targetFrame = FloatingLayout.place(
            panelTopLeftFrame: panelFrame,
            primaryHeight: primaryHeight,
            screenFrames: screenFrames,
            visibleFrames: visibleFrames
        )
        panel.setFrame(targetFrame, display: true)
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        lastFloatingFrameTopLeft = FloatingLayout.topLeftFrame(forAppKit: panel.frame, primaryHeight: primaryHeight)
        lastYesButtonFrameTopLeft = topLeftRect(for: yesButton)
        lastNoButtonFrameTopLeft = topLeftRect(for: noButton)
    }

    private func topLeftRect(for view: NSView) -> CGRect? {
        guard view.window === panel else { return nil }
        let inWindow = view.convert(view.bounds, to: nil)
        let onScreen = panel.convertToScreen(inWindow)
        return FloatingLayout.topLeftFrame(forAppKit: onScreen, primaryHeight: primaryHeight)
    }
}
