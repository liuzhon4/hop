import AppKit
import ApplicationServices
import Foundation

func val(_ e: AXUIElement, _ a: String) -> Any? {
    var raw: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, a as CFString, &raw) == .success ? raw : nil
}
func str(_ e: AXUIElement, _ a: String) -> String? { val(e, a) as? String }
func els(_ raw: Any?) -> [AXUIElement] {
    guard let raw, let arr = raw as? [Any] else { return [] }
    return arr.compactMap { v in
        let cf = v as CFTypeRef
        guard CFGetTypeID(cf) == AXUIElementGetTypeID() else { return nil }
        return (cf as! AXUIElement)
    }
}
func children(_ e: AXUIElement) -> [AXUIElement] { els(val(e, kAXChildrenAttribute as String)) }
func finderApp() -> AXUIElement? {
    guard let f = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.finder" }) else { return nil }
    return AXUIElementCreateApplication(f.processIdentifier)
}
func finderWindows(_ app: AXUIElement) -> [AXUIElement] {
    var ws = els(val(app, kAXWindowsAttribute as String)).filter {
        str($0, kAXRoleAttribute as String) == "AXWindow" && str($0, kAXIdentifierAttribute as String) == "FinderWindow"
    }
    if let f = val(app, kAXFocusedWindowAttribute as String) {
        let cf = f as CFTypeRef
        if CFGetTypeID(cf) == AXUIElementGetTypeID() {
            let fe = cf as! AXUIElement
            if str(fe, kAXRoleAttribute as String) == "AXWindow", str(fe, kAXIdentifierAttribute as String) == "FinderWindow",
               !ws.contains(where: { CFEqual($0, fe) }) { ws.append(fe) }
        }
    }
    return ws
}
func descendants(_ root: AXUIElement, maxNodes: Int = 1200, maxDepth: Int = 12) -> [AXUIElement] {
    var out: [AXUIElement] = []
    var q: [(AXUIElement, Int)] = [(root, 0)]
    while !q.isEmpty && out.count < maxNodes {
        let (e, d) = q.removeFirst()
        if d > 0 { out.append(e) }
        if d < maxDepth { for c in children(e) { q.append((c, d + 1)) } }
    }
    return out
}
func windowPathDir(_ w: AXUIElement) -> String? {
    var best: String?
    var q: [(AXUIElement, Int, Bool)] = [(w, 0, false)]
    while !q.isEmpty {
        let (e, d, inPath) = q.removeFirst()
        let role = str(e, kAXRoleAttribute as String) ?? ""
        let ident = str(e, kAXIdentifierAttribute as String) ?? ""
        let desc = str(e, kAXDescriptionAttribute as String) ?? ""
        let isPath = inPath || (role == "AXList" && (ident == "path" || desc == "path"))
        if isPath && role == "AXStaticText" {
            if let raw = val(e, "AXURL") {
                let s = (raw as? String) ?? (raw as? NSURL)?.absoluteString ?? (raw as? URL)?.absoluteString
                if let s, let u = URL(string: s) {
                    let p = u.standardizedFileURL.resolvingSymlinksInPath().path
                    if best == nil || p.count > best!.count { best = p }
                }
            }
        }
        if d < 14 { for c in children(e) { q.append((c, d + 1, isPath)) } }
    }
    return best
}
let a = CommandLine.arguments
guard a.count >= 2 else { fputs("usage: finder-action <press-tab|select-window|close-window> ...\n", stderr); exit(2) }
guard let app = finderApp() else { print("NO_FINDER"); exit(1) }
let windows = finderWindows(app)
switch a[1] {
case "press-tab":
    guard a.count >= 3 else { exit(2) }
    let tabTitle = a[2]
    let windowFilter = a.count > 3 ? a[3] : nil
    var found = false
    for w in windows {
        if let windowFilter, windowPathDir(w) != windowFilter { continue }
        for e in [w] + descendants(w) {
            guard str(e, kAXRoleAttribute as String) == "AXRadioButton" else { continue }
            if str(e, kAXTitleAttribute as String) == tabTitle {
                let status = AXUIElementPerformAction(e, kAXPressAction as CFString)
                print("PRESSED tab=\(tabTitle) status=\(status.rawValue)")
                found = status == .success
                if found { break }
            }
        }
        if found { break }
    }
    exit(found ? 0 : 1)
case "select-window":
    guard a.count >= 3 else { exit(2) }
    let targetDir = a[2]
    guard let w = windows.first(where: { windowPathDir($0) == targetDir }) else { print("NO_WINDOW_FOR \(targetDir)"); exit(1) }
    let status = AXUIElementPerformAction(w, kAXRaiseAction as CFString)
    print("RAISED dir=\(targetDir) status=\(status.rawValue)")
    exit(status == .success ? 0 : 1)
case "activate-and-raise":
    guard a.count >= 3 else { exit(2) }
    let targetDir = a[2]
    guard let w = windows.first(where: { windowPathDir($0) == targetDir }) else { print("NO_WINDOW_FOR \(targetDir)"); exit(1) }
    guard let f = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.finder" }) else { exit(1) }
    _ = f.activate(options: [.activateAllWindows])
    Thread.sleep(forTimeInterval: 0.3)
    let status = AXUIElementPerformAction(w, kAXRaiseAction as CFString)
    Thread.sleep(forTimeInterval: 0.3)
    print("ACTIVATED_RAISED dir=\(targetDir) status=\(status.rawValue)")
    exit(status == .success ? 0 : 1)
case "close-window":
    guard a.count >= 3 else { exit(2) }
    let targetDir = a[2]
    guard let w = windows.first(where: { windowPathDir($0) == targetDir }) else { print("NO_WINDOW_FOR \(targetDir)"); exit(1) }
    var closeButton: AXUIElement?
    for e in [w] + descendants(w, maxNodes: 200, maxDepth: 4) {
        if str(e, kAXRoleAttribute as String) == "AXButton" && str(e, kAXSubroleAttribute as String) == "AXCloseButton" { closeButton = e; break }
    }
    guard let closeButton else { print("NO_CLOSE_BUTTON"); exit(1) }
    let status = AXUIElementPerformAction(closeButton, kAXPressAction as CFString)
    print("CLOSED dir=\(targetDir) status=\(status.rawValue)")
    exit(status == .success ? 0 : 1)
default:
    exit(2)
}
