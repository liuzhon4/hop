import AppKit
import Foundation
import PanelHelperCore

@main
@MainActor
enum PanelHelperMain {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
    }
}
