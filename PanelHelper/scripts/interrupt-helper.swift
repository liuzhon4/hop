import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Darwin
import Foundation

func axValue(_ element: AXUIElement, _ attribute: String) -> Any? {
    var raw: CFTypeRef?
    let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &raw)
    return result == .success ? raw : nil
}

func axString(_ element: AXUIElement, _ attribute: String) -> String? {
    axValue(element, attribute) as? String
}

func axElement(_ raw: Any) -> AXUIElement? {
    let cf = raw as CFTypeRef
    guard CFGetTypeID(cf) == AXUIElementGetTypeID() else { return nil }
    return (cf as! AXUIElement)
}

func axElements(_ raw: Any) -> [AXUIElement] {
    guard let array = raw as? [Any] else { return [] }
    return array.compactMap(axElement)
}

func frontmostPID() -> pid_t? {
    RunLoop.current.run(mode: .default, before: Date())
    return NSWorkspace.shared.frontmostApplication?.processIdentifier
}

func appRoots(_ pid: pid_t) -> [AXUIElement] {
    let application = AXUIElementCreateApplication(pid)
    var roots = axElements(axValue(application, kAXWindowsAttribute as String) as Any)
    if let focused = axElement(axValue(application, kAXFocusedWindowAttribute as String) as Any) {
        roots.append(focused)
    }
    return roots
}

func descendants(_ root: AXUIElement, maxNodes: Int = 300, maxDepth: Int = 8) -> [AXUIElement] {
    var output: [AXUIElement] = []
    var queue: [(AXUIElement, Int)] = [(root, 0)]
    while !queue.isEmpty && output.count < maxNodes {
        let (element, depth) = queue.removeFirst()
        if depth > 0 { output.append(element) }
        if depth >= maxDepth { continue }
        for child in axElements(axValue(element, kAXChildrenAttribute as String) as Any) {
            queue.append((child, depth + 1))
        }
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

func waitFrontmost(_ target: pid_t, _ timeout: TimeInterval) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if frontmostPID() == target { return true }
        Thread.sleep(forTimeInterval: 0.02)
    } while Date() < deadline
    return frontmostPID() == target
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first else {
    fputs("usage: interrupt-helper <command> ...\n", stderr)
    exit(2)
}

switch command {
case "frontmost":
    print(frontmostPID() ?? -1)

case "activate":
    guard arguments.count >= 2, let target = pid_t(arguments[1]),
          let application = NSRunningApplication(processIdentifier: target) else {
        fputs("invalid pid\n", stderr)
        exit(2)
    }
    let deadline = Date().addingTimeInterval(2.0)
    var matched = false
    var requested = false
    while true {
        if frontmostPID() == target {
            matched = true
            break
        }
        if Date() >= deadline { break }
        requested = application.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
        Thread.sleep(forTimeInterval: 0.08)
    }
    print("activated=\(requested) frontmost=\(frontmostPID() ?? -1) target=\(target)")
    exit(matched ? 0 : 1)

case "watch-goto":
    guard arguments.count >= 4, let panelhostPID = pid_t(arguments[1]),
          let timeoutMs = Int(arguments[3]) else { exit(2) }
    let pidFile = arguments[2]
    let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
    let application = AXUIElementCreateApplication(panelhostPID)
    var probePID: pid_t = 0
    while probePID == 0 {
        if let text = try? String(contentsOfFile: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           let parsed = pid_t(text) {
            probePID = parsed
            break
        }
        if Date() >= deadline {
            print("MISSED no-pidfile")
            exit(1)
        }
        usleep(100)
    }
    while Date() < deadline {
        if kill(probePID, 0) != 0 {
            print("MISSED probe-exited")
            exit(1)
        }
        if let focused = axElement(axValue(application, kAXFocusedWindowAttribute as String) as Any),
           axString(focused, kAXRoleAttribute as String) == "AXSheet",
           axString(focused, kAXIdentifierAttribute as String) == "GoToWindow" {
            if kill(probePID, SIGSTOP) == 0 {
                print("STOPPED pid=\(probePID)")
                exit(0)
            }
            print("MISSED kill-failed")
            exit(1)
        }
        usleep(150)
    }
    print("MISSED timeout")
    exit(1)

case "has-goto":
    guard arguments.count >= 2, let panelhostPID = pid_t(arguments[1]) else { exit(2) }
    let application = AXUIElementCreateApplication(panelhostPID)
    let present: Bool
    if let focused = axElement(axValue(application, kAXFocusedWindowAttribute as String) as Any),
       axString(focused, kAXRoleAttribute as String) == "AXSheet",
       axString(focused, kAXIdentifierAttribute as String) == "GoToWindow" {
        present = true
    } else {
        present = false
    }
    print(present ? 1 : 0)

case "post-esc":
    guard arguments.count >= 2, let panelhostPID = pid_t(arguments[1]) else { exit(2) }
    guard frontmostPID() == panelhostPID else {
        print("NOT_FRONTMOST frontmost=\(frontmostPID() ?? -1)")
        exit(1)
    }
    let source = CGEventSource(stateID: .hidSystemState)
    guard let down = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false) else { exit(2) }
    down.flags = []
    up.flags = []
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.15)
    print("ESC_POSTED")

case "press-id":
    guard arguments.count >= 3, let panelhostPID = pid_t(arguments[1]) else { exit(2) }
    guard let button = findButton(panelhostPID, identifier: arguments[2]) else {
        print("NOT_FOUND")
        exit(1)
    }
    let status = AXUIElementPerformAction(button, kAXPressAction as CFString)
    Thread.sleep(forTimeInterval: 0.2)
    print("PRESSED status=\(status.rawValue)")
    exit(status == .success ? 0 : 1)

case "press-title":
    guard arguments.count >= 3, let panelhostPID = pid_t(arguments[1]) else { exit(2) }
    guard let button = findButton(panelhostPID, title: arguments[2]) else {
        print("NOT_FOUND")
        exit(1)
    }
    let status = AXUIElementPerformAction(button, kAXPressAction as CFString)
    Thread.sleep(forTimeInterval: 0.2)
    print("PRESSED status=\(status.rawValue)")
    exit(status == .success ? 0 : 1)

case "hold-lock":
    guard arguments.count >= 2, let seconds = Double(arguments[1]) else { exit(2) }
    let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".hop/safety-store", isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let lockURL = directory.appendingPathComponent("navigation.lock")
    let descriptor = lockURL.path.withCString { Darwin.open($0, O_RDWR | O_CREAT, S_IRUSR | S_IWUSR) }
    guard descriptor >= 0 else { print("OPEN_FAILED"); exit(2) }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { print("LOCK_BUSY"); exit(1) }
    print("LOCKED")
    fflush(stdout)
    Thread.sleep(forTimeInterval: seconds)
    flock(descriptor, LOCK_UN)
    Darwin.close(descriptor)

case "secure-hold":
    guard arguments.count >= 4, let maxSeconds = Double(arguments[3]) else { exit(2) }
    let readyFile = arguments[1]
    let stopFile = arguments[2]
    _ = EnableSecureEventInput()
    let enabled = IsSecureEventInputEnabled()
    try? "enabled=\(enabled)\n".write(toFile: readyFile, atomically: true, encoding: .utf8)
    let deadline = Date().addingTimeInterval(maxSeconds)
    while Date() < deadline {
        if FileManager.default.fileExists(atPath: stopFile) { break }
        Thread.sleep(forTimeInterval: 0.02)
    }
    _ = DisableSecureEventInput()
    print("SECURE_RELEASED wasEnabled=\(enabled) now=\(IsSecureEventInputEnabled())")

default:
    fputs("unknown command: \(command)\n", stderr)
    exit(2)
}
