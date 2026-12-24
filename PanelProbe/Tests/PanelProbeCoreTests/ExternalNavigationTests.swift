import ApplicationServices
import Foundation
@testable import PanelProbeCore

final class FakeExternalAXReading: ExternalAXReading {
    var isTruncated = false
    var panels: [AXElementIdentity] = []
    var sheets: [AXElementIdentity] = []
    var fields: [AXElementIdentity] = []
    var directory: ExternalDirectoryEvidence
    var windowNumberValue = 9001
    var pathValue = ""
    var focusedFlag = true
    var focusedField: AXElementIdentity?
    var sheetReadCount = 0
    var directoryEvidenceReads = 0
    var directoryEvidenceDelay: TimeInterval = 0
    var onSheetRead: (() -> Void)?

    init(directory: ExternalDirectoryEvidence) {
        self.directory = directory
    }

    func openPanels() throws -> [AXElementIdentity] { panels }
    func goToSheets(panel: AXElementIdentity) throws -> [AXElementIdentity] {
        sheetReadCount += 1
        onSheetRead?()
        return sheets
    }
    func pathFields(sheet: AXElementIdentity) throws -> [AXElementIdentity] { fields }
    func stringValue(_ element: AXElementIdentity, attribute: String) throws -> String? {
        attribute == kAXValueAttribute ? pathValue : nil
    }
    func boolValue(_ element: AXElementIdentity, attribute: String) throws -> Bool? {
        attribute == kAXFocusedAttribute ? focusedFlag : nil
    }
    func focusedElement() throws -> AXElementIdentity? { focusedField }
    func directoryEvidence(panel: AXElementIdentity) throws -> ExternalDirectoryEvidence {
        directoryEvidenceReads += 1
        if directoryEvidenceDelay > 0 { Thread.sleep(forTimeInterval: directoryEvidenceDelay) }
        return directory
    }
    func windowNumber(panel: AXElementIdentity) throws -> Int { windowNumberValue }
}

@MainActor
enum ExternalNavigationTests {
    static let tests: [TestCase] = [
        ("external accepts arbitrary bundle when structure valid", acceptsArbitraryBundle),
        ("derive external directory evidence", deriveDirectoryEvidence),
        ("external panel token is deterministic", deterministicToken),
        ("external inspect stage is read only", inspectStageReadOnly),
        ("external goTo stage stops before preparation", goToStageStops),
        ("external prepare stage stops before Return", prepareStageStops),
        ("external confirm sends one Return and consumes token", confirmSucceeds),
        ("external alreadyAtTarget sends zero events", alreadyAtTarget),
        ("external inconsistent directory evidence aborts", inconsistentDirectoryAborts),
        ("external empty target aborts zero events", emptyTargetAborts),
        ("external manifest authorizer rejects bundle mismatch", manifestAuthorizerRejectsBundleMismatch),
        ("external token mismatch aborts zero events", tokenMismatchAborts),
        ("external consumed token blocks second Return", consumedTokenBlocksReplay),
        ("live authorizer accepts arbitrary bundle without manifest approval", liveAuthorizerRunsConfirm),
        ("panel identity skips expensive directory evidence", panelIdentitySkipsDirectoryEvidence),
        ("slow directory evidence does not expire final lease", slowDirectoryEvidenceDoesNotExpireLease)
    ]

    static func acceptsArbitraryBundle() throws {
        for bundle in ["com.apple.TextEdit", "com.example.Other", "com.anthropic.claudefordesktop"] {
            let fixture = try makeFixture(stage: .confirm, bundle: bundle)
            defer { fixture.cleanup() }
            let result = try fixture.controller.run(
                manifest: fixture.manifest, context: fixture.context, nowUptime: 100.5
            )
            try expectEqual(result.outcome.state, .succeeded, "structural panel succeeds for \(bundle): \(result.outcome.reason)")
            try expectEqual(result.outcome.returnDownPostCount, 1, "one Return for \(bundle)")
            try expect(try GenerationTokenLedger(directory: fixture.safetyStore).contains(fixture.token), "token consumed for \(bundle)")
        }
    }

    static func deriveDirectoryEvidence() throws {
        let sameParent = ExternalDirectoryEvidence.derive(
            itemURLs: ["/tmp/a/one.txt", "/tmp/a/two.txt"],
            selectedItemURLs: ["/tmp/a/one.txt"],
            selectedRowCount: 1,
            rowCount: 2,
            listViewPresent: true,
            wherePopupValue: "a"
        )
        try expectEqual(sameParent.directoryPath, "/tmp/a", "shared parent directory")
        try expectEqual(sameParent.selectedRowCount, 1, "selected row count")

        let mixed = ExternalDirectoryEvidence.derive(
            itemURLs: ["/tmp/a/one.txt", "/tmp/b/two.txt"],
            selectedItemURLs: [],
            selectedRowCount: 0,
            rowCount: 2,
            listViewPresent: true,
            wherePopupValue: nil
        )
        try expect(!mixed.isConsistent, "mixed parents are inconsistent")
        try expect(mixed.directoryPath == nil, "mixed parents have no directory")

        let empty = ExternalDirectoryEvidence.derive(
            itemURLs: [],
            selectedItemURLs: [],
            selectedRowCount: 0,
            rowCount: 0,
            listViewPresent: true,
            wherePopupValue: "empty"
        )
        try expect(empty.directoryPath == nil, "empty view has no directory path")
        try expect(empty.isConsistent, "empty view is consistent")
    }

    static func deterministicToken() throws {
        let boot = "boot-uuid"
        let first = ExternalPanelToken.make(
            bundleIdentifier: "com.apple.TextEdit", processIdentifier: 42,
            windowNumber: 8258, bootSessionUUID: boot
        )
        let second = ExternalPanelToken.make(
            bundleIdentifier: "com.apple.TextEdit", processIdentifier: 42,
            windowNumber: 8258, bootSessionUUID: boot
        )
        let otherWindow = ExternalPanelToken.make(
            bundleIdentifier: "com.apple.TextEdit", processIdentifier: 42,
            windowNumber: 8259, bootSessionUUID: boot
        )
        try expectEqual(first, second, "same panel yields same token")
        try expect(first != otherWindow, "different window yields different token")
    }

    static func inspectStageReadOnly() throws {
        let fixture = try makeFixture(stage: .inspect)
        defer { fixture.cleanup() }
        let result = try fixture.controller.run(
            manifest: fixture.manifest, context: fixture.context, nowUptime: 100.5
        )
        try expectEqual(result.outcome.state, .succeeded, "inspect succeeds")
        try expect(result.auditEvents.isEmpty, "inspect has no mutation audit")
        try expectEqual(result.outcome.goToPostCount, 0, "inspect has no goTo")
        try expectEqual(result.outcome.returnDownPostCount, 0, "inspect has no Return")
    }

    static func goToStageStops() throws {
        let fixture = try makeFixture(stage: .goTo)
        defer { fixture.cleanup() }
        let result = try fixture.controller.run(
            manifest: fixture.manifest, context: fixture.context, nowUptime: 100.5
        )
        try expectEqual(result.outcome.state, .succeeded, "goTo stage: \(result.outcome.reason)")
        try expectEqual(result.outcome.goToPostCount, 1, "one goTo")
        try expect(!result.auditEvents.contains { $0.mutation == .pathWrite || $0.mutation == .focus }, "goTo cannot write or focus")
        try expectEqual(result.outcome.returnDownPostCount, 0, "goTo cannot Return")
        try expectEqual(fixture.setterCalls(), 0, "goTo has no AX setters")
        try expectEqual(fixture.poster.downCount, 0, "goTo cannot post Return")
    }

    static func prepareStageStops() throws {
        let fixture = try makeFixture(stage: .prepare)
        defer { fixture.cleanup() }
        let result = try fixture.controller.run(
            manifest: fixture.manifest, context: fixture.context, nowUptime: 100.5
        )
        try expectEqual(result.outcome.state, .succeeded, "prepare stage: \(result.outcome.reason)")
        try expect(result.auditEvents.contains { $0.phase == .confirmed && $0.mutation == .pathWrite }, "prepare writes once")
        try expect(result.auditEvents.contains { $0.phase == .confirmed && $0.mutation == .focus }, "prepare focuses once")
        try expectEqual(result.outcome.returnDownPostCount, 0, "prepare cannot Return")
        try expectEqual(fixture.setterCalls(), 2, "prepare has one write and one focus")
        try expectEqual(fixture.poster.downCount, 0, "prepare posts no Return")
    }

    static func confirmSucceeds() throws {
        let fixture = try makeFixture(stage: .confirm)
        defer { fixture.cleanup() }
        let result = try fixture.controller.run(
            manifest: fixture.manifest, context: fixture.context, nowUptime: 100.5
        )
        try expectEqual(result.outcome.state, .succeeded, "confirm succeeds: \(result.outcome.reason)")
        try expectEqual(result.outcome.returnDownPostCount, 1, "one Return down")
        try expectEqual(result.outcome.returnUpPostCount, 1, "one Return up")
        try expectEqual(fixture.poster.goToCount, 1, "one goTo")
        try expectEqual(fixture.poster.downCount, 1, "one posted down")
        try expectEqual(fixture.poster.upCount, 1, "one posted up")
        try expectEqual(result.auditEvents.count, 10, "five mutations attempted and confirmed")
        try expectEqual(result.selectedPaths, [], "no selected item")
        try expectEqual(result.frontmostBefore, 42, "frontmost before")
        try expectEqual(result.frontmostAfter, 42, "frontmost after")
        try expectEqual(
            result.finalDirectory.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path },
            fixture.target.path,
            "final directory target"
        )
        try expect(try GenerationTokenLedger(directory: fixture.safetyStore).contains(fixture.token), "token consumed before Return")
    }

    static func alreadyAtTarget() throws {
        let fixture = try makeFixture(stage: .confirm, initialDirectoryIsTarget: true)
        defer { fixture.cleanup() }
        let result = try fixture.controller.run(
            manifest: fixture.manifest, context: fixture.context, nowUptime: 100.5
        )
        try expectEqual(result.outcome.state, .alreadyAtTarget, "already at target")
        try expectEqual(result.outcome.goToAttemptCount, 0, "no goTo attempt")
        try expectEqual(result.outcome.returnDownAttemptCount, 0, "no Return attempt")
        try expect(result.auditEvents.isEmpty, "no audit events")
        try expectEqual(fixture.poster.goToCount, 0, "no goTo posted")
        try expectEqual(fixture.poster.downCount, 0, "no Return posted")
    }

    static func inconsistentDirectoryAborts() throws {
        let fixture = try makeFixture(stage: .confirm)
        defer { fixture.cleanup() }
        fixture.fake.directory = ExternalDirectoryEvidence.derive(
            itemURLs: [fixture.otherFile, fixture.targetFile],
            selectedItemURLs: [], selectedRowCount: 0, rowCount: 2,
            listViewPresent: true, wherePopupValue: nil
        )
        let result = try fixture.controller.run(
            manifest: fixture.manifest, context: fixture.context, nowUptime: 100.5
        )
        try expectEqual(result.outcome.state, .aborted, "inconsistent directory aborts")
        try expectEqual(result.outcome.goToAttemptCount, 0, "no goTo")
        try expectEqual(result.outcome.returnDownAttemptCount, 0, "no Return")
        try expect(result.auditEvents.isEmpty, "no audit")
        try expectEqual(fixture.poster.downCount, 0, "no Return posted")
    }

    static func emptyTargetAborts() throws {
        let fixture = try makeFixture(stage: .confirm, targetHasItem: false)
        defer { fixture.cleanup() }
        let result = try fixture.controller.run(
            manifest: fixture.manifest, context: fixture.context, nowUptime: 100.5
        )
        try expectEqual(result.outcome.state, .aborted, "empty target aborts")
        try expectEqual(result.outcome.goToAttemptCount, 0, "no goTo")
        try expectEqual(result.outcome.returnDownAttemptCount, 0, "no Return")
        try expectEqual(fixture.poster.downCount, 0, "no Return posted")
    }

    static func manifestAuthorizerRejectsBundleMismatch() throws {
        let fixture = try makeFixture(stage: .confirm, bundle: "com.example.Other")
        defer { fixture.cleanup() }
        let manifest = makeManifest(
            stage: .confirm, bundle: "com.apple.TextEdit",
            token: fixture.token, targetPath: fixture.target.path
        )
        let context = ExperimentAuthorizationContext(
            bundleIdentifier: "com.example.Other", processIdentifier: 42,
            token: fixture.token, targetPath: fixture.target.path
        )
        do {
            _ = try fixture.controller.run(manifest: manifest, context: context, nowUptime: 100.5)
            throw TestFailure(description: "mismatched expected bundle must be rejected")
        } catch ExperimentAuthorizationError.bundleMismatch {}
        try expectEqual(fixture.poster.goToCount, 0, "no goTo posted")
        try expectEqual(fixture.poster.downCount, 0, "no Return posted")
        try expectEqual(fixture.setterCalls(), 0, "no AX setters")
    }

    static func tokenMismatchAborts() throws {
        let fixture = try makeFixture(stage: .confirm)
        defer { fixture.cleanup() }
        let wrongToken = ExternalPanelToken.make(
            bundleIdentifier: fixture.bundle, processIdentifier: 42,
            windowNumber: 9002, bootSessionUUID: fixture.bootUUID
        )
        let manifest = makeManifest(
            stage: .confirm, bundle: fixture.bundle, token: wrongToken,
            targetPath: fixture.target.path
        )
        let context = ExperimentAuthorizationContext(
            bundleIdentifier: fixture.bundle, processIdentifier: 42,
            token: wrongToken, targetPath: fixture.target.path
        )
        let result = try fixture.controller.run(
            manifest: manifest, context: context, nowUptime: 100.5
        )
        try expectEqual(result.outcome.state, .aborted, "token mismatch aborts")
        try expect(result.outcome.reason.contains("authorized token does not match live panel"), "token mismatch reason: \(result.outcome.reason)")
        try expectEqual(result.outcome.goToAttemptCount, 0, "no goTo")
        try expectEqual(result.outcome.returnDownAttemptCount, 0, "no Return")
        try expectEqual(fixture.poster.downCount, 0, "no Return posted")
    }

    static func consumedTokenBlocksReplay() throws {
        let fixture = try makeFixture(stage: .confirm)
        defer { fixture.cleanup() }
        _ = try fixture.controller.run(
            manifest: fixture.manifest, context: fixture.context, nowUptime: 100.5
        )
        // Reset the fake panel to a non-target, non-sheet state with the same live token.
        fixture.fake.directory = fixture.otherEvidence
        fixture.fake.sheets = [AXElementIdentity(element: AXUIElementCreateApplication(2))]
        fixture.fake.pathValue = ""
        let secondPoster = EventPosterSpy()
        secondPoster.upHook = { fixture.fake.sheets = [] }
        let setter: AXMutationClient.Setter = { element, attribute, value in
            if attribute == kAXValueAttribute { fixture.fake.pathValue = value as? String ?? "" }
            if attribute == kAXFocusedAttribute {
                fixture.fake.focusedFlag = true
                fixture.fake.focusedField = element
            }
        }
        let controller = ExternalExperimentController(
            reader: fixture.fake,
            targetPath: fixture.target.path,
            setter: setter,
            poster: secondPoster,
            authorizer: fixture.authorizer,
            safetyStore: fixture.safetyStore,
            hostContextProvider: fixture.hostContextProvider
        )
        let secondManifest = makeManifest(
            stage: .confirm, bundle: fixture.bundle, token: fixture.token,
            targetPath: fixture.target.path
        )
        let result = try controller.run(
            manifest: secondManifest, context: fixture.context, nowUptime: 100.6
        )
        try expectEqual(result.outcome.state, .aborted, "consumed token aborts")
        try expect(result.outcome.reason.contains("generation token already consumed"), "consumed token reason: \(result.outcome.reason)")
        try expectEqual(result.outcome.returnDownAttemptCount, 0, "no Return attempt")
        try expectEqual(secondPoster.downCount, 0, "no second Return posted")
        try expectEqual(secondPoster.upCount, 0, "no second Return up posted")
    }

    static func liveAuthorizerRunsConfirm() throws {
        let fixture = try makeFixture(stage: .confirm, bundle: "com.anthropic.claudefordesktop")
        defer { fixture.cleanup() }
        var manifest = fixture.manifest
        manifest.approvalRecord = ""
        let controller = ExternalExperimentController(
            reader: fixture.fake,
            targetPath: fixture.target.path,
            setter: { element, attribute, value in
                if attribute == kAXValueAttribute { fixture.fake.pathValue = value as? String ?? "" }
                if attribute == kAXFocusedAttribute {
                    fixture.fake.focusedFlag = true
                    fixture.fake.focusedField = element
                }
            },
            poster: fixture.poster,
            authorizer: LiveExternalNavigationAuthorizing(),
            safetyStore: fixture.safetyStore,
            hostContextProvider: fixture.hostContextProvider
        )
        let result = try controller.run(manifest: manifest, context: fixture.context, nowUptime: 100.5)
        try expectEqual(result.outcome.state, .succeeded, "live authorizer confirm succeeds")
        try expectEqual(result.outcome.returnDownPostCount, 1, "live confirm posts one Return")
        try expect(try GenerationTokenLedger(directory: fixture.safetyStore).contains(fixture.token), "live token consumed")
    }

    static func panelIdentitySkipsDirectoryEvidence() throws {
        let fixture = try makeFixture(stage: .confirm)
        defer { fixture.cleanup() }
        let reader = fixture.fake
        reader.directoryEvidenceReads = 0
        let driver = SystemExternalNavigationDriver(
            processIdentifier: 42, reader: reader, targetPath: fixture.target.path,
            hostContextProvider: fixture.hostContextProvider
        )
        _ = try driver.panel()
        try expectEqual(reader.directoryEvidenceReads, 1, "full panel reads directory evidence once")
        for _ in 0..<3 {
            let identity = try driver.panelIdentity()
            try expectEqual(identity.token, fixture.token, "identity evidence keeps token")
        }
        try expectEqual(reader.directoryEvidenceReads, 1, "identity-only revalidation never reads directory rows")
    }

    static func slowDirectoryEvidenceDoesNotExpireLease() throws {
        let fixture = try makeFixture(stage: .confirm, bundle: "com.moonshot.kimichat")
        defer { fixture.cleanup() }
        fixture.fake.directoryEvidenceDelay = 0.6
        let result = try fixture.controller.run(
            manifest: fixture.manifest, context: fixture.context, nowUptime: 100.5
        )
        try expectEqual(result.outcome.state, .succeeded, "slow directory evidence stays outside final lease: \(result.outcome.reason)")
        try expectEqual(result.outcome.returnDownPostCount, 1, "Return still sent once")
        try expectEqual(result.outcome.goToPostCount, 1, "one goTo")
    }

    static func makeManifest(
        stage: ExperimentStage,
        bundle: String,
        token: GenerationToken,
        targetPath: String
    ) -> ExperimentManifest {
        var manifest = ExperimentManifest(
            experimentID: "ext-\(stage.rawValue)-\(UUID().uuidString)",
            stage: stage,
            expectedBundleID: bundle,
            expectedProcessIdentifier: 42,
            token: token,
            targetPath: targetPath,
            createdAtUptime: 100,
            expiresAtUptime: 101,
            approvalRecord: "",
            statusFilePath: ""
        )
        manifest.approvalRecord = "user-approved:\(ManifestExperimentAuthorizing.digest(manifest))"
        return manifest
    }

    struct Fixture {
        let root: URL
        let safetyStore: URL
        let target: URL
        let targetFile: String
        let otherFile: String
        let otherEvidence: ExternalDirectoryEvidence
        let bundle: String
        let bootUUID: String
        let token: GenerationToken
        let fake: FakeExternalAXReading
        let poster: EventPosterSpy
        let authorizer: ExternalManifestExperimentAuthorizing
        let controller: ExternalExperimentController
        let manifest: ExperimentManifest
        let context: ExperimentAuthorizationContext
        let hostContextProvider: () -> NavigationHostContext
        let setterCalls: () -> Int

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }

    static func makeFixture(
        stage: ExperimentStage,
        bundle: String = "com.apple.TextEdit",
        targetHasItem: Bool = true,
        initialDirectoryIsTarget: Bool = false
    ) throws -> Fixture {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("external-nav-\(UUID().uuidString)", isDirectory: true)
        let safetyStore = root.appendingPathComponent("safety", isDirectory: true)
        let target = root.appendingPathComponent("target", isDirectory: true)
        let other = root.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: safetyStore, withIntermediateDirectories: true)
        let otherPath = other.appendingPathComponent("other.txt").path
        FileManager.default.createFile(atPath: otherPath, contents: Data("other".utf8))
        let targetPath = target.appendingPathComponent("marker.txt").path
        if targetHasItem {
            FileManager.default.createFile(atPath: targetPath, contents: Data("marker".utf8))
        }
        let otherEvidence = ExternalDirectoryEvidence.derive(
            itemURLs: [otherPath], selectedItemURLs: [], selectedRowCount: 0,
            rowCount: 1, listViewPresent: true, wherePopupValue: "other"
        )
        let targetEvidence = ExternalDirectoryEvidence.derive(
            itemURLs: targetHasItem ? [targetPath] : [], selectedItemURLs: [],
            selectedRowCount: 0, rowCount: targetHasItem ? 1 : 0,
            listViewPresent: true, wherePopupValue: "target"
        )
        let bootUUID = try BootSession.uuid()
        let token = ExternalPanelToken.make(
            bundleIdentifier: bundle, processIdentifier: 42,
            windowNumber: 9001, bootSessionUUID: bootUUID
        )
        let fake = FakeExternalAXReading(directory: initialDirectoryIsTarget ? targetEvidence : otherEvidence)
        fake.panels = [AXElementIdentity(element: AXUIElementCreateApplication(1))]
        fake.sheets = [AXElementIdentity(element: AXUIElementCreateApplication(2))]
        fake.fields = [AXElementIdentity(element: AXUIElementCreateApplication(3))]
        fake.focusedField = fake.fields[0]
        fake.focusedFlag = true
        fake.windowNumberValue = 9001
        let poster = EventPosterSpy()
        poster.upHook = {
            fake.sheets = []
            fake.directory = targetEvidence
        }
        final class Counter: @unchecked Sendable { var value = 0 }
        let counter = Counter()
        let setter: AXMutationClient.Setter = { element, attribute, value in
            counter.value += 1
            if attribute == kAXValueAttribute {
                fake.pathValue = value as? String ?? ""
            }
            if attribute == kAXFocusedAttribute {
                fake.focusedFlag = true
                fake.focusedField = element
            }
        }
        let authorizer = ExternalManifestExperimentAuthorizing(directory: safetyStore)
        let hostProvider: () -> NavigationHostContext = {
            NavigationHostContext(
                isTrusted: true, frontmostProcessIdentifier: 42,
                bundleIdentifier: bundle, isSecureInput: false
            )
        }
        let controller = ExternalExperimentController(
            reader: fake,
            targetPath: target.path,
            setter: setter,
            poster: poster,
            authorizer: authorizer,
            safetyStore: safetyStore,
            hostContextProvider: hostProvider
        )
        let manifest = makeManifest(
            stage: stage, bundle: bundle, token: token, targetPath: target.path
        )
        let context = ExperimentAuthorizationContext(
            bundleIdentifier: bundle, processIdentifier: 42,
            token: token, targetPath: target.path
        )
        return Fixture(
            root: root,
            safetyStore: safetyStore,
            target: target,
            targetFile: targetPath,
            otherFile: otherPath,
            otherEvidence: otherEvidence,
            bundle: bundle,
            bootUUID: bootUUID,
            token: token,
            fake: fake,
            poster: poster,
            authorizer: authorizer,
            controller: controller,
            manifest: manifest,
            context: context,
            hostContextProvider: hostProvider,
            setterCalls: { counter.value }
        )
    }
}
