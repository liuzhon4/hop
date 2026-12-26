import AppKit
import PanelHelperCore

@MainActor
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let accessibilityItem = NSMenuItem(title: "辅助功能权限：未授权", action: nil, keyEquivalent: "")
    private let settingsItem = NSMenuItem(title: "设置…", action: nil, keyEquivalent: ",")
    private let updateItem = NSMenuItem(title: "检查更新…", action: nil, keyEquivalent: "")
    private let quitItem = NSMenuItem(title: "退出 轻跳", action: nil, keyEquivalent: "")

    var onOpenPermissions: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onCheckUpdates: (() -> Void)?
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
        settingsItem.target = self
        settingsItem.action = #selector(settingsSelected)
        updateItem.target = self
        updateItem.action = #selector(updateSelected)
        quitItem.target = self
        quitItem.action = #selector(quitSelected)

        menu.addItem(accessibilityItem)
        menu.addItem(settingsItem)
        menu.addItem(updateItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)
        statusItem.menu = menu
    }

    func update(permissionMode: AuthorizationMode) {
        switch permissionMode {
        case .globalOverride:
            accessibilityItem.title = "辅助功能权限：已授权（所有 App）"
        case .perApp:
            accessibilityItem.title = "辅助功能权限：已授权（仅所选 App）"
        case .legacy:
            accessibilityItem.title = "辅助功能权限：已授权"
        case .notAuthorized:
            accessibilityItem.title = "辅助功能权限：未授权（点击配置）"
        }
    }

    func updateUpdateTitle(_ title: String) {
        updateItem.title = title
    }

    @objc private func accessibilitySelected() { onOpenPermissions?() }
    @objc private func settingsSelected() { onOpenSettings?() }
    @objc private func updateSelected() { onCheckUpdates?() }
    @objc private func quitSelected() { onQuit?() }
}
