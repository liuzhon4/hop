import AppKit
import ApplicationServices
import Foundation

func val(_ e: AXUIElement, _ a: String) -> Any? {
    var raw: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, a as CFString, &raw) == .success ? raw : nil
}
func str(_ e: AXUIElement, _ a: String) -> String? { val(e, a) as? String }
func num(_ e: AXUIElement, _ a: String) -> Double? { (val(e, a) as? NSNumber)?.doubleValue }
func boolAttr(_ e: AXUIElement, _ a: String) -> Bool? { (val(e, a) as? NSNumber)?.boolValue }
func el(_ raw: Any?) -> AXUIElement? {
    guard let raw else { return nil }
    let cf = raw as CFTypeRef
    guard CFGetTypeID(cf) == AXUIElementGetTypeID() else { return nil }
    return (cf as! AXUIElement)
}
func els(_ raw: Any?) -> [AXUIElement] {
    guard let raw, let arr = raw as? [Any] else { return [] }
    return arr.compactMap(el)
}
func frame(_ e: AXUIElement) -> [Double]? {
    var rawP: CFTypeRef?
    var rawS: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &rawP) == .success,
          AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &rawS) == .success,
          let rawP, let rawS,
          CFGetTypeID(rawP) == AXValueGetTypeID(), CFGetTypeID(rawS) == AXValueGetTypeID() else { return nil }
    var pt = CGPoint.zero
    var sz = CGSize.zero
    guard AXValueGetValue(rawP as! AXValue, .cgPoint, &pt),
          AXValueGetValue(rawS as! AXValue, .cgSize, &sz) else { return nil }
    return [Double(pt.x), Double(pt.y), Double(sz.width), Double(sz.height)]
}
func urlString(_ e: AXUIElement, _ a: String) -> String? {
    guard let raw = val(e, a) else { return nil }
    if let s = raw as? String { return s }
    if let u = raw as? NSURL { return u.absoluteString }
    if let u = raw as? URL { return u.absoluteString }
    return nil
}
func resolvedPath(_ e: AXUIElement) -> String? {
    guard let raw = urlString(e, "AXURL"), let u = URL(string: raw) else { return nil }
    return u.standardizedFileURL.resolvingSymlinksInPath().path
}
func children(_ e: AXUIElement) -> [AXUIElement] {
    els(val(e, kAXChildrenAttribute as String))
}

let finder = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.finder" })
var report: [String: Any] = [
    "finderPID": finder?.processIdentifier ?? -1,
    "finderRunning": finder != nil,
]
var windowsOut: [[String: Any]] = []
if let finder {
    let app = AXUIElementCreateApplication(finder.processIdentifier)
    let focused = el(val(app, kAXFocusedWindowAttribute as String))
    var windows = els(val(app, kAXWindowsAttribute as String)).filter {
        str($0, kAXRoleAttribute as String) == "AXWindow" && str($0, kAXIdentifierAttribute as String) == "FinderWindow"
    }
    if let focused, str(focused, kAXRoleAttribute as String) == "AXWindow",
       str(focused, kAXIdentifierAttribute as String) == "FinderWindow",
       !windows.contains(where: { CFEqual($0, focused) }) {
        windows.append(focused)
    }
    report["focusedWindowTitle"] = focused.flatMap { str($0, kAXTitleAttribute as String) }
    report["focusedWindowIdentifier"] = focused.flatMap { str($0, kAXIdentifierAttribute as String) }
    for (idx, w) in windows.enumerated() {
        var pathItems: [[String: Any]] = []
        var fileItems: [[String: Any]] = []
        var tabCandidates: [[String: Any]] = []
        var visited = 0
        var queue: [(AXUIElement, Int, Bool)] = [(w, 0, false)]
        while !queue.isEmpty && visited < 2500 {
            let (e, depth, inPathList) = queue.removeFirst()
            visited += 1
            let role = str(e, kAXRoleAttribute as String) ?? ""
            let ident = str(e, kAXIdentifierAttribute as String) ?? ""
            let desc = str(e, kAXDescriptionAttribute as String) ?? ""
            let title = str(e, kAXTitleAttribute as String) ?? ""
            let value = val(e, kAXValueAttribute as String).map { "\($0)" } ?? ""
            let isPathList = inPathList || (role == "AXList" && (ident == "path" || desc == "path"))
            if isPathList && role == "AXStaticText", let p = resolvedPath(e) {
                pathItems.append(["name": value, "path": p, "frame": frame(e) ?? []])
            } else if !isPathList, role != "AXStaticText", let p = resolvedPath(e) {
                var item: [String: Any] = ["role": role, "name": value.isEmpty ? title : value, "path": p]
                if let f = frame(e) { item["frame"] = f }
                fileItems.append(item)
            }
            if ["AXTabGroup", "AXRadioButton", "AXTab", "AXRadioGroup"].contains(role) {
                var item: [String: Any] = ["role": role, "identifier": ident, "description": desc, "title": title, "value": value]
                if let f = frame(e) { item["frame"] = f }
                if let sel = boolAttr(e, "AXSelected") { item["selected"] = sel }
                tabCandidates.append(item)
            }
            if depth < 14 {
                for c in children(e) { queue.append((c, depth + 1, isPathList)) }
            }
        }
        var item: [String: Any] = [
            "index": idx,
            "title": str(w, kAXTitleAttribute as String) ?? "",
            "frame": frame(w) ?? [],
            "isFocused": focused.map { CFEqual($0, w) } ?? false,
            "isMain": boolAttr(w, kAXMainAttribute as String) ?? false,
            "pathItems": pathItems,
            "fileItems": fileItems,
            "tabCandidates": tabCandidates,
            "visited": visited,
        ]
        item["pathDirectory"] = pathItems.compactMap { $0["path"] as? String }.max { $0.count < $1.count }
        windowsOut.append(item)
    }
}
report["windows"] = windowsOut
let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
if CommandLine.arguments.count > 1 {
    try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
    print("wrote \(CommandLine.arguments[1]) windows=\(windowsOut.count)")
} else {
    print(String(data: data, encoding: .utf8) ?? "{}")
}
