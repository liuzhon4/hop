import AppKit
import ApplicationServices
import Foundation

func val(_ e: AXUIElement, _ a: String) -> Any? {
    var r: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, a as CFString, &r) == .success ? r : nil
}
func str(_ e: AXUIElement, _ a: String) -> String? { val(e, a) as? String }
func els(_ raw: Any?) -> [AXUIElement] {
    guard let raw, let a = raw as? [Any] else { return [] }
    return a.compactMap { v in
        let cf = v as CFTypeRef
        guard CFGetTypeID(cf) == AXUIElementGetTypeID() else { return nil }
        return (cf as! AXUIElement)
    }
}
let args = CommandLine.arguments
guard args.count >= 3, let pid = pid_t(args[1]) else {
    fputs("usage: press-menu-item <pid> <title>\n", stderr); exit(2)
}
let title = args[2]
let app = AXUIElementCreateApplication(pid)
var queue: [AXUIElement] = [app]
var visited = 0
var target: AXUIElement?
while !queue.isEmpty && visited < 5000 {
    let e = queue.removeFirst(); visited += 1
    if str(e, kAXRoleAttribute as String) == "AXMenuItem", str(e, kAXTitleAttribute as String) == title {
        target = e; break
    }
    for c in els(val(e, kAXChildrenAttribute as String)) { queue.append(c) }
}
guard let target else {
    print("MENU_ITEM_NOT_FOUND \(title)"); exit(1)
}
let status = AXUIElementPerformAction(target, kAXPressAction as CFString)
print("PRESSED_MENU \(title) status=\(status.rawValue)")
exit(status == .success ? 0 : 1)
