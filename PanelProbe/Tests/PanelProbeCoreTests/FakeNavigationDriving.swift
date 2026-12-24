import Foundation
import PanelProbeCore

final class FakeNavigationDriving: NavigationDriving {
    typealias Element = String

    var now: Double = 100
    var trusted = true
    var frontmostPID: Int32 = 42
    var bundleID = "com.liuzhon4.hop.panelhost"
    var secureInput = false
    var targetPath = "/target"
    var targetExists = true
    var targetIsDirectory = true
    var uniqueOpenPanel = true
    var truncated = false
    var stableToken = true
    var axNonce = "nonce-1"
    var panelElement = "panel-1"
    var sheetElement = "sheet-1"
    var fieldElement = "field-1"
    var isGoToWindow = true
    var uniquePathField = true
    var uniqueGoToWindow = true
    var fieldValue = "/start"
    var focused = false
    var goToPostCount = 0
    var goToPostError = false
    var pathWriteCount = 0
    var focusCount = 0
    var returnDownPostCount = 0
    var returnUpPostCount = 0
    var defaultButtonPressCount = 0
    var postDownError = false
    var postUpError = false
    var postDownHook: (() -> Void)?
    var sheetHook: (() -> Void)?
    var writeHook: (() -> Void)?
    var verificationDirectory: String?
    var verificationStatusDirectory: String?
    var verificationStatusSelectedPaths: [String]?
    var verificationSelectedPaths: [String] = []
    var verificationSheetPresent = false
    var verificationFrontmostMatches = true
    var verificationStatus: PanelHostStatus?
    var heartbeatStopped = false
    var status: PanelHostStatus

    init() {
        status = PanelHostStatus(
            schemaVersion: 1, hostInstanceID: "host-1", processIdentifier: 42,
            generation: 7, panelNonce: "nonce-1", writeSequence: 0,
            updatedAtUptime: now, state: "open", directoryPath: "/start", selectedPaths: []
        )
    }

    func nowUptime() -> Double { now }

    func hostContext() -> NavigationHostContext {
        NavigationHostContext(
            isTrusted: trusted, frontmostProcessIdentifier: frontmostPID,
            bundleIdentifier: bundleID, isSecureInput: secureInput
        )
    }

    func panel() -> NavigationPanelEvidence<String> {
        if !heartbeatStopped {
            status.writeSequence += 1
            status.updatedAtUptime = now
        }
        return NavigationPanelEvidence(
            element: panelElement, axPanelNonce: axNonce, status: status,
            hasUniqueOpenPanel: uniqueOpenPanel, isTruncated: truncated,
            hasStableGenerationToken: stableToken,
            targetExists: targetExists, targetIsDirectory: targetIsDirectory
        )
    }

    func sendGoToShortcut() throws {
        goToPostCount += 1
        if goToPostError { throw FakeError.postFailed }
    }

    func goToSheet(panel: String) throws -> NavigationGoSheetEvidence<String> {
        sheetHook?()
        return NavigationGoSheetEvidence(
            panel: panelElement, sheet: sheetElement, field: fieldElement,
            isGoToWindow: isGoToWindow, hasUniquePathField: uniquePathField,
            hasUniqueGoToWindow: uniqueGoToWindow
        )
    }

    func writePath(_ path: String, to field: String) throws {
        writeHook?()
        pathWriteCount += 1
        fieldValue = path
    }

    func readPath(field: String) throws -> String { fieldValue }

    func focus(field: String) throws {
        focusCount += 1
        focused = true
    }

    func isFocused(field: String) throws -> Bool { focused }

    func makeReturnEvents() throws -> NavigationReturnEvents {
        postDownHook?()
        return NavigationReturnEvents()
    }

    func postReturnDown(_ events: NavigationReturnEvents) throws {
        returnDownPostCount += 1
        if postDownError { throw FakeError.postFailed }
    }

    func postReturnUp(_ events: NavigationReturnEvents) throws {
        returnUpPostCount += 1
        if postUpError { throw FakeError.postFailed }
    }

    func verification(
        panel: String,
        sheet: String,
        token: GenerationToken,
        previousWriteSequence: UInt64
    ) throws -> NavigationVerification<String> {
        status.writeSequence += 1
        status.updatedAtUptime = now
        var finalStatus = verificationStatus ?? status
        finalStatus.directoryPath = verificationStatusDirectory ?? (verificationDirectory ?? targetPath)
        finalStatus.selectedPaths = verificationStatusSelectedPaths ?? verificationSelectedPaths
        return NavigationVerification(
            panel: panelElement,
            goSheetConfirmedAbsent: !verificationSheetPresent,
            status: finalStatus,
            directoryPath: verificationDirectory ?? targetPath,
            selectedPaths: verificationSelectedPaths,
            frontmostMatches: verificationFrontmostMatches
        )
    }

    enum FakeError: Error { case postFailed }
}
