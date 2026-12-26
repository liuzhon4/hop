import AppKit
import ApplicationServices
import Carbon
import Foundation

public final class SystemNavigationDriver: NavigationDriving {
    public typealias Element = AXElementIdentity

    private let processIdentifier: Int32
    private let snapshotter: LiveAXSnapshotter
    private let reader: AXReading
    private let statusURL: URL?
    private let targetPath: String
    private let fixtureHost: Bool
    private let mutationClient: AXMutationClient?
    private let eventBackend: CGEventBackend?
    private let authorization: ExperimentAuthorization?
    private let hostContextProvider: (() -> NavigationHostContext)?
    private let statusProvider: (() throws -> PanelHostStatus)?

    public init(
        processIdentifier: Int32,
        snapshotter: LiveAXSnapshotter = LiveAXSnapshotter(),
        reader: AXReading? = nil,
        statusURL: URL? = nil,
        targetPath: String,
        fixtureHost: Bool? = nil,
        mutationClient: AXMutationClient? = nil,
        eventBackend: CGEventBackend? = nil,
        authorization: ExperimentAuthorization? = nil,
        hostContextProvider: (() -> NavigationHostContext)? = nil,
        statusProvider: (() throws -> PanelHostStatus)? = nil
    ) {
        let isFixture = fixtureHost ?? (
            NSRunningApplication(processIdentifier: processIdentifier)?.bundleIdentifier == "com.liuzhon4.hop.panelhost"
        )
        self.processIdentifier = processIdentifier
        self.snapshotter = snapshotter
        self.reader = reader ?? AXReadClient(
            processIdentifier: processIdentifier,
            allowsMessageFallback: isFixture
        )
        self.statusURL = statusURL
        self.targetPath = targetPath
        self.fixtureHost = isFixture
        self.mutationClient = mutationClient
        self.eventBackend = eventBackend
        self.authorization = authorization
        self.hostContextProvider = hostContextProvider
        self.statusProvider = statusProvider
    }

    public func readOpenPanelSnapshot() throws -> PanelSnapshot {
        try snapshotter.snapshot(processIdentifier: processIdentifier)
    }

    public func nowUptime() -> Double {
        ProcessInfo.processInfo.systemUptime
    }

    public func hostContext() -> NavigationHostContext {
        if let hostContextProvider { return hostContextProvider() }
        // NSWorkspace caches frontmostApplication until the run loop delivers
        // workspace notifications; pump once so a foreground switch is observed.
        RunLoop.current.run(mode: .default, before: Date())
        let bundleIdentifier = NSRunningApplication(processIdentifier: processIdentifier)?.bundleIdentifier
        return NavigationHostContext(
            isTrusted: bundleIdentifier.map { AccessibilityPermission.isTrusted(for: [$0]) } ?? AXIsProcessTrusted(),
            frontmostProcessIdentifier: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            bundleIdentifier: bundleIdentifier,
            isSecureInput: IsSecureEventInputEnabled()
        )
    }

    public func panel() throws -> NavigationPanelEvidence<AXElementIdentity> {
        let panels = try reader.openPanels()
        guard panels.count == 1, !reader.isTruncated else {
            throw NavigationError.invalidEvidence("open panel is missing, ambiguous, or truncated")
        }
        let panel = panels[0]
        let nonce = try reader.oracleNonce(panel: panel)
        let status = try readStatus()
        _ = try OracleStatusValidator.validate(
            status: status,
            panelNonce: nonce,
            expectedPID: processIdentifier,
            hostInstanceID: status.hostInstanceID,
            generation: status.generation,
            previousWriteSequence: nil,
            nowUptime: nowUptime(),
            maximumAge: 0.5
        )
        try NavigationTargetConsistency.validate(driverTarget: targetPath, requestTarget: targetPath)
        var isDirectory = ObjCBool(false)
        let exists = FileManager.default.fileExists(atPath: targetPath, isDirectory: &isDirectory)
        return NavigationPanelEvidence(
            element: panel,
            axPanelNonce: nonce,
            status: status,
            hasUniqueOpenPanel: true,
            isTruncated: false,
            hasStableGenerationToken: fixtureHost,
            targetExists: exists,
            targetIsDirectory: isDirectory.boolValue
        )
    }

    public func goToSheet(panel: AXElementIdentity) throws -> NavigationGoSheetEvidence<AXElementIdentity> {
        let deadline = Date().addingTimeInterval(1.5)
        while true {
            let sheets = try reader.goToSheets(panel: panel)
            guard sheets.count <= 1 else {
                throw NavigationError.invalidEvidence("GoToWindow is ambiguous")
            }
            if sheets.count == 1 {
                let fields = try reader.pathFields(sheet: sheets[0])
                guard fields.count <= 1 else {
                    throw NavigationError.invalidEvidence("PathTextField is ambiguous")
                }
                if fields.count == 1 {
                    return NavigationGoSheetEvidence(
                        panel: panel,
                        sheet: sheets[0],
                        field: fields[0],
                        isGoToWindow: true,
                        hasUniquePathField: true,
                        hasUniqueGoToWindow: true
                    )
                }
            }
            if Date() >= deadline { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw NavigationError.invalidEvidence("GoToWindow is missing or ambiguous")
    }

    public func readPath(field: AXElementIdentity) throws -> String {
        guard let path = try reader.stringValue(field, attribute: kAXValueAttribute) else {
            throw NavigationError.invalidEvidence("path field has no string value")
        }
        return path
    }

    public func isFocused(field: AXElementIdentity) throws -> Bool {
        let flag = try reader.boolValue(field, attribute: kAXFocusedAttribute) ?? false
        let focused = try reader.focusedElement()
        return flag && focused == field
    }

    public func verification(
        panel: AXElementIdentity,
        sheet: AXElementIdentity,
        token: GenerationToken,
        previousWriteSequence: UInt64
    ) throws -> NavigationVerification<AXElementIdentity> {
        let deadline = Date().addingTimeInterval(1.5)
        var currentPanel: AXElementIdentity?
        var latestDirectory: String?
        while true {
            do {
                if currentPanel == nil {
                    let initialPanels = try reader.openPanels()
                    guard initialPanels.count == 1,
                          !reader.isTruncated,
                          initialPanels[0] == panel else {
                        throw NavigationError.invalidEvidence("verification panel is replaced, missing, or truncated")
                    }
                    guard try reader.oracleNonce(panel: initialPanels[0]) == token.panelNonce else {
                        throw NavigationError.invalidEvidence("verification nonce mismatch")
                    }
                    currentPanel = initialPanels[0]
                }
                if let currentPanel, try reader.goToSheets(panel: currentPanel).isEmpty {
                    Thread.sleep(forTimeInterval: 0.05)
                    if try reader.goToSheets(panel: currentPanel).isEmpty {
                        let status = statusURL == nil ? nil : try readStatus()
                        latestDirectory = try status?.directoryPath ?? reader.documentPath(panel: currentPanel)
                        let frontmost = hostContext().frontmostProcessIdentifier == processIdentifier
                        if frontmost, status?.selectedPaths.isEmpty ?? true,
                           canonical(latestDirectory) == canonical(targetPath) {
                            let latestPanels = try reader.openPanels()
                            guard latestPanels.count == 1,
                                  !reader.isTruncated,
                                  latestPanels[0] == currentPanel,
                                  try reader.oracleNonce(panel: latestPanels[0]) == token.panelNonce else {
                                throw NavigationError.invalidEvidence("panel changed during verification")
                            }
                            if let status {
                                _ = try OracleStatusValidator.validate(
                                    status: status,
                                    panelNonce: token.panelNonce,
                                    expectedPID: processIdentifier,
                                    hostInstanceID: token.hostInstanceID,
                                    generation: token.generation,
                                    previousWriteSequence: previousWriteSequence,
                                    nowUptime: nowUptime(),
                                    maximumAge: 0.5
                                )
                            }
                            return NavigationVerification(
                                panel: latestPanels[0],
                                goSheetConfirmedAbsent: true,
                                status: status,
                                directoryPath: latestDirectory,
                                selectedPaths: status?.selectedPaths ?? [],
                                frontmostMatches: true
                            )
                        }
                    }
                }
            } catch is AXReadError {
                // A dismissing sheet can transiently invalidate AX elements; a read error
                // never proves absence, so retry until the deadline.
            }
            if Date() >= deadline { break }
            Thread.sleep(forTimeInterval: 0.05)
        }

        let status = statusURL == nil ? nil : try readStatus()
        return NavigationVerification(
            panel: currentPanel,
            goSheetConfirmedAbsent: false,
            status: status,
            directoryPath: latestDirectory,
            selectedPaths: status?.selectedPaths ?? [],
            frontmostMatches: hostContext().frontmostProcessIdentifier == processIdentifier
        )
    }

    private func canonical(_ path: String?) -> String? {
        path.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path }
    }

    private func readStatus() throws -> PanelHostStatus {
        if let statusProvider { return try statusProvider() }
        guard let statusURL else { throw NavigationError.invalidEvidence("status URL is required") }
        return try JSONDecoder().decode(PanelHostStatus.self, from: Data(contentsOf: statusURL))
    }

    public func sendGoToShortcut() throws {
        guard let eventBackend else { throw NavigationError.realEventsDisabled }
        try eventBackend.sendGoToShortcut(authorization: authorization)
    }
    public func writePath(_ path: String, to field: AXElementIdentity) throws {
        guard let mutationClient else { throw NavigationError.realEventsDisabled }
        try mutationClient.writePath(path, to: field, authorization: authorization)
    }
    public func focus(field: AXElementIdentity) throws {
        guard let mutationClient else { throw NavigationError.realEventsDisabled }
        try mutationClient.focus(field: field, authorization: authorization)
    }
    public func makeReturnEvents() throws -> NavigationReturnEvents {
        guard let eventBackend else { throw NavigationError.realEventsDisabled }
        return try eventBackend.makeReturnEvents(authorization: authorization)
    }
    public func postReturnDown(_ events: NavigationReturnEvents) throws {
        guard let eventBackend else { throw NavigationError.realEventsDisabled }
        try eventBackend.postReturnDown(events, authorization: authorization)
    }
    public func postReturnUp(_ events: NavigationReturnEvents) throws {
        guard let eventBackend else { throw NavigationError.realEventsDisabled }
        try eventBackend.postReturnUp(events, authorization: authorization)
    }
}
