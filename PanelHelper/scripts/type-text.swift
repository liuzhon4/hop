import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else { fputs("usage: type-text <text>\n", stderr); exit(2) }
let text = CommandLine.arguments[1]
let source = CGEventSource(stateID: .hidSystemState)
let units = Array(text.utf16)
for chunkStart in stride(from: 0, to: units.count, by: 16) {
    let chunk = Array(units[chunkStart..<min(chunkStart + 16, units.count)])
    guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { exit(2) }
    down.flags = []
    up.flags = []
    down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
    up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.02)
}
Thread.sleep(forTimeInterval: 0.1)
print("typed \(units.count) utf16 units")
