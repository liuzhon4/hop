import AppKit
import ApplicationServices
import Foundation

func axValue(_ element: AXUIElement, _ attribute: String) -> Any? {
    var raw: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success ? raw : nil
}
func axString(_ element: AXUIElement, _ attribute: String) -> String? { axValue(element, attribute) as? String }
func axElements(_ raw: Any?) -> [AXUIElement] {
    guard let raw, let array = raw as? [Any] else { return [] }
    let cf = raw as CFTypeRef
    guard CFGetTypeID(cf) == CFArrayGetTypeID() else { return [] }
    return array.compactMap { value in
        let item = value as CFTypeRef
        guard CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
        return item as! AXUIElement
    }
}
let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.finder" })
var windows: [[String: Any]] = []
if let running {
    let application = AXUIElementCreateApplication(running.processIdentifier)
    for window in axElements(axValue(application, kAXWindowsAttribute as String)) {
        guard axString(window, kAXRoleAttribute as String) == "AXWindow",
              axString(window, kAXIdentifierAttribute as String) == "FinderWindow" else { continue }
        windows.append(["title": axString(window, kAXTitleAttribute as String) ?? ""])
    }
}
let report: [String: Any] = [
    "finderPID": running?.processIdentifier ?? -1,
    "finderWindowCount": windows.count,
    "finderWindows": windows
]
let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
if CommandLine.arguments.count > 1 {
    try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
    print("wrote \(CommandLine.arguments[1]) windows=\(windows.count)")
} else {
    print(String(data: data, encoding: .utf8) ?? "{}")
}
