import ApplicationServices
import Foundation
import PanelProbeCore

final class FakeAXReading: AXReading {
    var panels: [AXElementIdentity] = []
    var sheets: [AXElementIdentity] = []
    var fields: [AXElementIdentity] = []
    var nonce = "nonce-1"
    var pathValue = "/tmp"
    var focused = true
    var appFocusedElement: AXElementIdentity?
    var document: String? = "/tmp"
    var isTruncated = false
    var sheetReadCount = 0
    var sheetReadFailuresRemaining = 0
    var onSheetRead: (() -> Void)?

    func openPanels() throws -> [AXElementIdentity] { panels }
    func goToSheets(panel: AXElementIdentity) throws -> [AXElementIdentity] {
        sheetReadCount += 1
        if sheetReadFailuresRemaining > 0 {
            sheetReadFailuresRemaining -= 1
            throw AXReadError.readFailed("AXRole", -25202)
        }
        let result = sheets
        onSheetRead?()
        return result
    }
    func pathFields(sheet: AXElementIdentity) throws -> [AXElementIdentity] { fields }
    func oracleNonce(panel: AXElementIdentity) throws -> String { nonce }
    func stringValue(_ element: AXElementIdentity, attribute: String) throws -> String? { pathValue }
    func boolValue(_ element: AXElementIdentity, attribute: String) throws -> Bool? { focused }
    func documentPath(panel: AXElementIdentity) throws -> String? { document }
    func focusedElement() throws -> AXElementIdentity? { appFocusedElement }
}

@MainActor
enum SystemNavigationDriverReadTests {
    static let tests: [TestCase] = [
        ("read valid panel evidence", readValidPanel),
        ("read unique sheet and field", readUniqueSheetAndField),
        ("reject ambiguous sheets", rejectAmbiguousSheets),
        ("read path and focus", readPathAndFocus),
        ("verify two absent sheet reads", verifyAbsentSheetReads),
        ("reject stale status in driver", rejectStaleStatusInDriver),
        ("reject truncated AX read", rejectTruncatedRead),
        ("reject external stable token", rejectExternalStableToken),
        ("reject replaced verification panel", rejectReplacedVerificationPanel),
        ("reject wrong verification nonce", rejectWrongVerificationNonce),
        ("reject mismatched app focused element", rejectMismatchedAppFocus),
        ("wait for go-to sheet to appear", waitForGoToSheetToAppear),
        ("wait for verification after Return", waitForVerificationAfterReturn),
        ("tolerate transient AX read error during verification", tolerateTransientReadErrorDuringVerification),
        ("reject persistent AX read error during verification", rejectPersistentReadErrorDuringVerification)
    ]

    static func validStatus() -> PanelHostStatus {
        PanelHostStatus(
            schemaVersion: 1, hostInstanceID: "host-1", processIdentifier: 42,
            generation: 7, panelNonce: "nonce-1", writeSequence: 4,
            updatedAtUptime: ProcessInfo.processInfo.systemUptime,
            state: "open", directoryPath: "/tmp", selectedPaths: []
        )
    }

    static func makeFixture() throws -> (FakeAXReading, SystemNavigationDriver, URL) {
        let fake = FakeAXReading()
        fake.panels = [AXElementIdentity(element: AXUIElementCreateApplication(1))]
        fake.sheets = [AXElementIdentity(element: AXUIElementCreateApplication(2))]
        fake.fields = [AXElementIdentity(element: AXUIElementCreateApplication(3))]
        fake.appFocusedElement = fake.fields[0]
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("driver-read-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let statusURL = directory.appendingPathComponent("status.json")
        try JSONEncoder().encode(validStatus()).write(to: statusURL)
        let driver = SystemNavigationDriver(
            processIdentifier: 42,
            reader: fake,
            statusURL: statusURL,
            targetPath: "/tmp",
            fixtureHost: true,
            hostContextProvider: {
                NavigationHostContext(
                    isTrusted: true,
                    frontmostProcessIdentifier: 42,
                    bundleIdentifier: "com.liuzhon4.hop.panelhost",
                    isSecureInput: false
                )
            }
        )
        return (fake, driver, directory)
    }

    static func readValidPanel() throws {
        let (_, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let panel = try driver.panel()
        try expectEqual(panel.axPanelNonce, "nonce-1", "AX nonce")
        try expectEqual(panel.status.generation, 7, "status generation")
        try expect(panel.hasUniqueOpenPanel && !panel.isTruncated, "valid unique complete panel")
    }

    static func readUniqueSheetAndField() throws {
        let (fake, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let evidence = try driver.goToSheet(panel: fake.panels[0])
        try expect(evidence.isGoToWindow && evidence.hasUniquePathField && evidence.hasUniqueGoToWindow, "unique read evidence")
    }

    static func rejectAmbiguousSheets() throws {
        let (fake, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        fake.sheets.append(AXElementIdentity(element: AXUIElementCreateApplication(4)))
        do {
            _ = try driver.goToSheet(panel: fake.panels[0])
            throw TestFailure(description: "multiple sheets must be rejected")
        } catch NavigationError.invalidEvidence {}
    }

    static func readPathAndFocus() throws {
        let (fake, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        try expectEqual(try driver.readPath(field: fake.fields[0]), "/tmp", "path value")
        try expect(try driver.isFocused(field: fake.fields[0]), "focus value")
    }

    static func verifyAbsentSheetReads() throws {
        let (fake, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        fake.sheets = []
        let token = GenerationToken(
            hostInstanceID: "host-1", processIdentifier: 42, generation: 7, panelNonce: "nonce-1"
        )
        let result = try driver.verification(
            panel: fake.panels[0], sheet: fake.fields[0], token: token, previousWriteSequence: 3
        )
        try expect(result.goSheetConfirmedAbsent, "two empty sheet reads")
        try expectEqual(fake.sheetReadCount, 2, "exactly two absence reads")
        try expectEqual(result.status?.directoryPath, "/tmp", "bound status directory")
    }

    static func rejectStaleStatusInDriver() throws {
        let (_, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        var stale = validStatus()
        stale.updatedAtUptime = 0
        let url = directory.appendingPathComponent("status.json")
        try JSONEncoder().encode(stale).write(to: url)
        do {
            _ = try driver.panel()
            throw TestFailure(description: "stale status must fail")
        } catch is OracleValidationError {}
    }

    static func rejectTruncatedRead() throws {
        let (fake, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        fake.isTruncated = true
        do {
            _ = try driver.panel()
            throw TestFailure(description: "truncated read must fail")
        } catch NavigationError.invalidEvidence {}
    }

    static func rejectExternalStableToken() throws {
        let (fake, _, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let external = SystemNavigationDriver(
            processIdentifier: 42, reader: fake,
            statusURL: directory.appendingPathComponent("status.json"),
            targetPath: "/tmp", fixtureHost: false
        )
        let panel = try external.panel()
        try expect(!panel.hasStableGenerationToken, "external app cannot get fixture token")
    }

    static func rejectReplacedVerificationPanel() throws {
        let (fake, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = fake.panels[0]
        fake.panels = [AXElementIdentity(element: AXUIElementCreateApplication(99))]
        fake.sheets = []
        do {
            _ = try driver.verification(
                panel: original, sheet: original,
                token: GenerationToken(hostInstanceID: "host-1", processIdentifier: 42, generation: 7, panelNonce: "nonce-1"),
                previousWriteSequence: 3
            )
            throw TestFailure(description: "replaced verification panel must fail")
        } catch NavigationError.invalidEvidence {}
    }

    static func rejectWrongVerificationNonce() throws {
        let (fake, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        fake.nonce = "other"
        fake.sheets = []
        do {
            _ = try driver.verification(
                panel: fake.panels[0], sheet: fake.panels[0],
                token: GenerationToken(hostInstanceID: "host-1", processIdentifier: 42, generation: 7, panelNonce: "nonce-1"),
                previousWriteSequence: 3
            )
            throw TestFailure(description: "wrong verification nonce must fail")
        } catch NavigationError.invalidEvidence {}
    }

    static func rejectMismatchedAppFocus() throws {
        let (fake, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        fake.appFocusedElement = AXElementIdentity(element: AXUIElementCreateApplication(99))
        try expect(!(try driver.isFocused(field: fake.fields[0])), "app focus belongs to another field")
    }

    static func waitForGoToSheetToAppear() throws {
        let (fake, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        fake.sheets = []
        fake.onSheetRead = {
            if fake.sheetReadCount == 1 {
                fake.sheets = [AXElementIdentity(element: AXUIElementCreateApplication(2))]
            }
        }

        let evidence = try driver.goToSheet(panel: fake.panels[0])

        try expect(evidence.isGoToWindow && evidence.hasUniquePathField, "sheet appears during bounded wait")
        try expectEqual(fake.sheetReadCount, 2, "one empty read then one ready read")
    }

    static func waitForVerificationAfterReturn() throws {
        let (fake, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        fake.onSheetRead = {
            if fake.sheetReadCount == 1 { fake.sheets = [] }
        }
        let token = GenerationToken(
            hostInstanceID: "host-1", processIdentifier: 42, generation: 7, panelNonce: "nonce-1"
        )

        let result = try driver.verification(
            panel: fake.panels[0], sheet: fake.sheets[0],
            token: token, previousWriteSequence: 3
        )

        try expect(result.goSheetConfirmedAbsent, "verification waits for go-to sheet to close")
        try expectEqual(fake.sheetReadCount, 3, "one present read and two absent reads")
    }

    static func tolerateTransientReadErrorDuringVerification() throws {
        let (fake, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        fake.sheets = []
        fake.sheetReadFailuresRemaining = 2
        let token = GenerationToken(
            hostInstanceID: "host-1", processIdentifier: 42, generation: 7, panelNonce: "nonce-1"
        )

        let result = try driver.verification(
            panel: fake.panels[0], sheet: fake.panels[0],
            token: token, previousWriteSequence: 3
        )

        try expect(result.goSheetConfirmedAbsent, "verification retries transient AX read errors")
        try expectEqual(fake.sheetReadCount, 4, "two failed reads then two clean absent reads")
    }

    static func rejectPersistentReadErrorDuringVerification() throws {
        let (fake, driver, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        fake.sheets = []
        fake.sheetReadFailuresRemaining = 1000
        let token = GenerationToken(
            hostInstanceID: "host-1", processIdentifier: 42, generation: 7, panelNonce: "nonce-1"
        )

        let result = try driver.verification(
            panel: fake.panels[0], sheet: fake.panels[0],
            token: token, previousWriteSequence: 3
        )

        try expect(!result.goSheetConfirmedAbsent, "persistent AX read errors never prove sheet absence")
    }
}
