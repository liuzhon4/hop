import AppKit
import ApplicationServices
import Carbon
import Foundation

func val(_ element: AXUIElement, _ attribute: String) -> Any? {
    var raw: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success ? raw : nil
}
func str(_ element: AXUIElement, _ attribute: String) -> String? { val(element, attribute) as? String }
func bool(_ element: AXUIElement, _ attribute: String) -> Bool? { (val(element, attribute) as? NSNumber)?.boolValue }
func el(_ raw: Any?) -> AXUIElement? {
    guard let raw else { return nil }
    let cf = raw as CFTypeRef
    guard CFGetTypeID(cf) == AXUIElementGetTypeID() else { return nil }
    return (cf as! AXUIElement)
}
func els(_ raw: Any?) -> [AXUIElement] {
    guard let raw, let array = raw as? [Any] else { return [] }
    return array.compactMap(el)
}

func findField(_ root: AXUIElement, depth: Int = 0) -> AXUIElement? {
    if str(root, kAXIdentifierAttribute as String) == "PathTextField" { return root }
    guard depth < 6 else { return nil }
    for child in els(val(root, kAXChildrenAttribute as String)) {
        if let found = findField(child, depth: depth + 1) { return found }
    }
    return nil
}

func findElement(_ root: AXUIElement, identifier: String, depth: Int = 0) -> AXUIElement? {
    if str(root, kAXIdentifierAttribute as String) == identifier { return root }
    guard depth < 7 else { return nil }
    let role = str(root, kAXRoleAttribute as String)
    if ["AXOutline", "AXRow", "AXList", "AXTable"].contains(role ?? "") { return nil }
    for child in els(val(root, kAXChildrenAttribute as String)) {
        if let found = findElement(child, identifier: identifier, depth: depth + 1) { return found }
    }
    return nil
}

func urlString(_ element: AXUIElement, _ attribute: String) -> String? {
    guard let raw = val(element, attribute) else { return nil }
    if let string = raw as? String { return string }
    if let url = raw as? NSURL { return url.absoluteString }
    if let url = raw as? URL { return url.absoluteString }
    return nil
}
func rowURL(_ row: AXUIElement, depth: Int = 0) -> String? {
    if depth > 0, let url = urlString(row, "AXURL"), !url.isEmpty { return url }
    guard depth < 4 else { return nil }
    for child in els(val(row, kAXChildrenAttribute as String)) {
        if let url = rowURL(child, depth: depth + 1) { return url }
    }
    return nil
}

let arguments = CommandLine.arguments
guard arguments.count >= 3, let pid = pid_t(arguments[1]) else {
    fputs("usage: ax-state <pid> <output.json>\n", stderr)
    exit(2)
}
let outputPath = arguments[2]
let application = AXUIElementCreateApplication(pid)
let windows = els(val(application, kAXWindowsAttribute as String))
let focusedWindow = el(val(application, kAXFocusedWindowAttribute as String))
let appFocusedElement = el(val(application, kAXFocusedUIElementAttribute as String))

var panelCandidates: [AXUIElement] = []
for window in windows {
    panelCandidates.append(window)
    for child in els(val(window, kAXChildrenAttribute as String)) {
        if str(child, kAXRoleAttribute as String) == "AXSheet" { panelCandidates.append(child) }
    }
}
if let focusedWindow { panelCandidates.append(focusedWindow) }
var panels: [AXUIElement] = []
for candidate in panelCandidates where str(candidate, kAXIdentifierAttribute as String) == "open-panel" {
    if !panels.contains(where: { CFEqual($0, candidate) }) { panels.append(candidate) }
}

let goToPresent = focusedWindow.map {
    str($0, kAXRoleAttribute as String) == "AXSheet" && str($0, kAXIdentifierAttribute as String) == "GoToWindow"
} ?? false
var pathValue: String?
var fieldFocusedFlag: Bool?
var appFocusedMatchesField: Bool?
if let focusedWindow, goToPresent, let field = findField(focusedWindow) {
    pathValue = str(field, kAXValueAttribute as String)
    fieldFocusedFlag = bool(field, kAXFocusedAttribute as String)
    appFocusedMatchesField = appFocusedElement.map { CFEqual($0, field) } ?? false
}

var report: [String: Any] = [
    "processIdentifier": pid,
    "bundleIdentifier": NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "",
    "goToWindowPresent": goToPresent,
    "stablePanelCount": panels.count
]
RunLoop.current.run(mode: .default, before: Date())
report["frontmostProcessIdentifier"] = Int32(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1)
report["secureInput"] = IsSecureEventInputEnabled()
if let pathValue { report["pathValue"] = pathValue }
if let fieldFocusedFlag { report["fieldAXFocused"] = fieldFocusedFlag }
if let appFocusedMatchesField { report["appFocusedMatchesField"] = appFocusedMatchesField }
if let panel = panels.first {
    report["panelRole"] = str(panel, kAXRoleAttribute as String) ?? ""
    report["panelIdentifier"] = str(panel, kAXIdentifierAttribute as String) ?? ""
    report["panelTitle"] = str(panel, kAXTitleAttribute as String) ?? ""
    if let popup = findElement(panel, identifier: "where popup") {
        report["wherePopupValue"] = str(popup, kAXValueAttribute as String) ?? ""
    }
    if let openButton = findElement(panel, identifier: "OKButton") {
        report["openButtonEnabled"] = bool(openButton, kAXEnabledAttribute as String) ?? false
    }
    if let outline = findElement(panel, identifier: "ListView") {
        let rows = els(val(outline, "AXRows"))
        let selectedRows = els(val(outline, "AXSelectedRows"))
        report["fileRowCount"] = rows.count
        report["selectedRowCount"] = selectedRows.count + rows.filter { row in bool(row, kAXSelectedAttribute as String) == true && !selectedRows.contains { sel in CFEqual(sel, row) } }.count
        var urls: [String] = []
        for row in rows.prefix(5) {
            if let raw = rowURL(row) {
                urls.append(URL(string: raw)?.standardizedFileURL.resolvingSymlinksInPath().path ?? raw)
            }
        }
        report["visibleItemURLs"] = urls
        let dirs = Set(urls.map { URL(fileURLWithPath: $0).deletingLastPathComponent().path })
        if dirs.count == 1, let dir = dirs.first { report["derivedDirectoryPath"] = dir }
    }
} else {
    report["panelPresent"] = false
}

let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
try data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
print("wrote \(outputPath)")
