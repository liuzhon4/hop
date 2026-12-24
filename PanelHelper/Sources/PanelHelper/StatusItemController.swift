import AppKit
import PanelHelperCore

@MainActor
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let accessibilityItem = NSMenuItem(title: "辅助功能权限：未授权", action: nil, keyEquivalent: "")
    private let quitItem = NSMenuItem(title: "退出 轻跳", action: nil, keyEquivalent: "")

    var onRequestAccessibility: (() -> Void)?
    var onQuit: (() -> Void)?

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        if let button = statusItem.button {
            if let image = NSImage(systemSymbolName: "folder", accessibilityDescription: "轻跳") {
                image.isTemplate = true
                button.image = image
            } else {
                button.title = "PH"
            }
            button.toolTip = "轻跳：是否跳转到最近访问的路径"
        }
        accessibilityItem.target = self
        accessibilityItem.action = #selector(accessibilitySelected)
        quitItem.target = self
        quitItem.action = #selector(quitSelected)

        menu.addItem(accessibilityItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)
        statusItem.menu = menu
    }

    func update(axTrusted: Bool) {
        accessibilityItem.title = axTrusted ? "辅助功能权限：已授权" : "辅助功能权限：未授权（点击授权）"
    }

    @objc private func accessibilitySelected() { onRequestAccessibility?() }
    @objc private func quitSelected() { onQuit?() }
}
