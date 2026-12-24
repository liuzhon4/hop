import AppKit
import Foundation
import PanelProbeCore

@main
@MainActor
enum PanelHostMain {
    static func main() {
        let application = NSApplication.shared
        let delegate = PanelHostApp()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        application.run()
    }
}

@MainActor
final class PanelHostApp: NSObject, NSApplicationDelegate {
    private enum OpenMode: String {
        case none
        case sheet
        case window
    }

    private var mainWindow: NSWindow?
    private var openPanel: NSOpenPanel?
    private var statusTimer: Timer?
    private var keyboardMonitor: Any?
    private var generation = 0
    private var selectedPaths: [String] = []
    private var state = "idle"
    private let hostInstanceID = UUID().uuidString
    private var panelNonce = ""
    private var writeSequence: UInt64 = 0
    private let statusFileURL: URL
    private let initialMode: OpenMode
    private var initialDirectoryURL: URL?
    private var disableOracleAccessory = false

    override init() {
        var mode = OpenMode.window
        var statusURL = try! PanelHostStatusLocation.makeDefault()
        var arguments = Array(CommandLine.arguments.dropFirst())
        while let argument = arguments.first {
            arguments.removeFirst()
            switch argument {
            case "--open-mode":
                if let value = arguments.first {
                    arguments.removeFirst()
                    mode = OpenMode(rawValue: value) ?? .window
                }
            case "--disable-oracle-accessory":
                disableOracleAccessory = true
            case "--initial-directory":
                if let value = arguments.first {
                    arguments.removeFirst()
                    initialDirectoryURL = URL(fileURLWithPath: value)
                }
            case "--status-file":
                if let value = arguments.first {
                    arguments.removeFirst()
                    statusURL = URL(fileURLWithPath: value)
                }
            default:
                break
            }
        }
        self.initialMode = mode
        self.statusFileURL = statusURL
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 240),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "PanelHost Main — Not an Open Panel"
        window.center()

        let label = NSTextField(labelWithString: "Read-only negative-control window\nUse the buttons to open a test panel.")
        label.alignment = .center
        label.frame = NSRect(x: 40, y: 130, width: 460, height: 60)

        let sheetButton = NSButton(title: "Open Sheet", target: self, action: #selector(openSheet))
        sheetButton.frame = NSRect(x: 110, y: 55, width: 140, height: 36)
        let windowButton = NSButton(title: "Open Window", target: self, action: #selector(openWindow))
        windowButton.frame = NSRect(x: 290, y: 55, width: 140, height: 36)

        let content = NSView(frame: window.contentRect(forFrameRect: window.frame))
        content.addSubview(label)
        content.addSubview(sheetButton)
        content.addSubview(windowButton)
        window.contentView = content
        window.makeKeyAndOrderFront(nil)
        mainWindow = window
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            fputs("PanelHost keyEvent type=\(event.type.rawValue) keyCode=\(event.keyCode) flags=\(event.modifierFlags.rawValue)\n", stderr)
            return event
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        writeStatus()

        if initialMode != .none {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.presentPanel(mode: self?.initialMode ?? .window)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @objc private func openSheet() {
        presentPanel(mode: .sheet)
    }

    @objc private func openWindow() {
        presentPanel(mode: .window)
    }

    private func presentPanel(mode: OpenMode) {
        guard openPanel == nil else { return }
        generation += 1
        selectedPaths = []
        state = "open"
        let panel = NSOpenPanel()
        panelNonce = UUID().uuidString
        if !disableOracleAccessory {
            let nonceView = NSTextField(labelWithString: panelNonce)
            nonceView.frame = NSRect(x: 0, y: 0, width: 320, height: 32)
            nonceView.setAccessibilityIdentifier("PanelHostOracleNonce")
            nonceView.setAccessibilityValue(panelNonce)
            panel.accessoryView = nonceView
            panel.message = "PanelHostOracleNonce: \(panelNonce)"
        }
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.directoryURL = initialDirectoryURL
        openPanel = panel
        startStatusTimer()

        switch mode {
        case .none:
            return
        case .sheet:
            guard let mainWindow else {
                state = "error"
                writeStatus()
                return
            }
            panel.beginSheetModal(for: mainWindow, completionHandler: completePanel)
        case .window:
            panel.begin(completionHandler: completePanel)
        }
        writeStatus()
    }

    private func completePanel(_ response: NSApplication.ModalResponse) {
        selectedPaths = response == .OK ? (openPanel?.urls.map(\.path) ?? []) : []
        state = "closed"
        statusTimer?.invalidate()
        statusTimer = nil
        openPanel = nil
        writeStatus()
    }

    private func startStatusTimer() {
        statusTimer?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.writeStatus() }
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
    }

    private func writeStatus() {
        writeSequence += 1
        let status = PanelHostStatus(
            schemaVersion: 1,
            hostInstanceID: hostInstanceID,
            processIdentifier: ProcessInfo.processInfo.processIdentifier,
            generation: generation,
            panelNonce: panelNonce,
            writeSequence: writeSequence,
            updatedAtUptime: ProcessInfo.processInfo.systemUptime,
            state: state,
            directoryPath: openPanel?.directoryURL?.path,
            selectedPaths: selectedPaths
        )
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try FileManager.default.createDirectory(
                at: statusFileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try encoder.encode(status).write(to: statusFileURL, options: .atomic)
        } catch {
            fputs("PanelHost status write failed: \(error)\n", stderr)
        }
    }
}
