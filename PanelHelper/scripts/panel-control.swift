import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

func axValue(_ element: AXUIElement, _ attribute: String) -> Any? {
    var raw: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success ? raw : nil
}
func axString(_ element: AXUIElement, _ attribute: String) -> String? { axValue(element, attribute) as? String }
func axElement(_ raw: Any?) -> AXUIElement? {
    guard let raw else { return nil }
    let cf = raw as CFTypeRef
    guard CFGetTypeID(cf) == AXUIElementGetTypeID() else { return nil }
    return (cf as! AXUIElement)
}
func axElements(_ raw: Any?) -> [AXUIElement] {
    guard let raw, let array = raw as? [Any] else { return [] }
    return array.compactMap(axElement)
}
func frontmostPID() -> pid_t? {
    RunLoop.current.run(mode: .default, before: Date())
    return NSWorkspace.shared.frontmostApplication?.processIdentifier
}
func appRoots(_ pid: pid_t) -> [AXUIElement] {
    let application = AXUIElementCreateApplication(pid)
    var roots = axElements(axValue(application, kAXWindowsAttribute as String))
    if let focused = axElement(axValue(application, kAXFocusedWindowAttribute as String)) { roots.append(focused) }
    return roots
}
func descendants(_ root: AXUIElement, maxNodes: Int = 300, maxDepth: Int = 8) -> [AXUIElement] {
    var output: [AXUIElement] = []
    var queue: [(AXUIElement, Int)] = [(root, 0)]
    while !queue.isEmpty && output.count < maxNodes {
        let (element, depth) = queue.removeFirst()
        if depth > 0 { output.append(element) }
        if depth >= maxDepth { continue }
        for child in axElements(axValue(element, kAXChildrenAttribute as String)) { queue.append((child, depth + 1)) }
    }
    return output
}
func findButton(_ pid: pid_t, identifier: String? = nil, title: String? = nil) -> AXUIElement? {
    for root in appRoots(pid) {
        for element in [root] + descendants(root) {
            guard axString(element, kAXRoleAttribute as String) == "AXButton" else { continue }
            if let identifier, axString(element, kAXIdentifierAttribute as String) != identifier { continue }
            if let title, axString(element, kAXTitleAttribute as String) != title { continue }
            return element
        }
    }
    return nil
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first else { exit(2) }
switch command {
case "frontmost":
    print(frontmostPID() ?? -1)
case "activate":
    guard arguments.count >= 2, let target = pid_t(arguments[1]),
          let application = NSRunningApplication(processIdentifier: target) else { exit(2) }
    let deadline = Date().addingTimeInterval(2.0)
    var matched = false
    while Date() < deadline {
        if frontmostPID() == target { matched = true; break }
        _ = application.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
        Thread.sleep(forTimeInterval: 0.08)
    }
    print("activated frontmost=\(frontmostPID() ?? -1) target=\(target)")
    exit(matched ? 0 : 1)
case "press-id":
    guard arguments.count >= 3, let pid = pid_t(arguments[1]),
          let button = findButton(pid, identifier: arguments[2]) else { print("NOT_FOUND"); exit(1) }
    let status = AXUIElementPerformAction(button, kAXPressAction as CFString)
    Thread.sleep(forTimeInterval: 0.2)
    print("PRESSED status=\(status.rawValue)")
    exit(status == .success ? 0 : 1)
case "press-title":
    guard arguments.count >= 3, let pid = pid_t(arguments[1]),
          let button = findButton(pid, title: arguments[2]) else { print("NOT_FOUND"); exit(1) }
    let status = AXUIElementPerformAction(button, kAXPressAction as CFString)
    Thread.sleep(forTimeInterval: 0.2)
    print("PRESSED status=\(status.rawValue)")
    exit(status == .success ? 0 : 1)
case "key":
    guard arguments.count >= 5, let pid = pid_t(arguments[1]),
          let keyCode = UInt16(arguments[2]),
          let flags = UInt64(arguments[3], radix: 16),
          let hold = UInt(arguments[4]) else { exit(2) }
    guard frontmostPID() == pid else { print("NOT_FRONTMOST"); exit(1) }
    let source = CGEventSource(stateID: .hidSystemState)
    guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: false) else { exit(2) }
    down.flags = CGEventFlags(rawValue: flags)
    up.flags = CGEventFlags(rawValue: flags)
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: Double(hold) / 1000.0)
    print("posted key=\(keyCode)")
default:
    exit(2)
}
