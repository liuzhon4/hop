import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let viewModel: SettingsViewModel

    init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 600),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "轻跳设置"
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: SettingsView(model: viewModel))
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(tab: SettingsViewModel.Tab?) {
        if let tab {
            viewModel.selectedTab = tab
        }
        viewModel.refreshStatus()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        viewModel.startPolling()
    }

    func windowDidMiniaturize(_ notification: Notification) {
        viewModel.stopPolling()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        viewModel.startPolling()
    }

    func windowWillClose(_ notification: Notification) {
        viewModel.stopPolling()
    }
}
