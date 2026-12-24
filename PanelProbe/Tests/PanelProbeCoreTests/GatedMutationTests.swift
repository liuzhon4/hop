import ApplicationServices
import Foundation
@testable import PanelProbeCore

final class EventPosterSpy: CGEventPosting {
    var goToCount = 0
    var makeReturnCount = 0
    var downCount = 0
    var upCount = 0
    var upHook: (() -> Void)?

    func postGoTo() throws { goToCount += 1 }
    func makeReturnEvents() throws -> NavigationReturnEvents {
        makeReturnCount += 1
        return NavigationReturnEvents()
    }
    func postReturnDown(_ events: NavigationReturnEvents) throws { downCount += 1 }
    func postReturnUp(_ events: NavigationReturnEvents) throws {
        upCount += 1
        upHook?()
    }
}

@MainActor
enum GatedMutationTests {
    static let tests: [TestCase] = [
        ("enforce AX mutation capabilities", enforceAXCapabilities),
        ("enforce event capabilities", enforceEventCapabilities),
        ("complete inspect stage without mutations", completeInspectStage),
        ("stop goTo stage before preparation", stopGoToBeforePreparation),
        ("stop prepare stage before Return", stopPrepareBeforeReturn),
        ("allow one complete confirm stage", allowOneConfirmStage),
        ("reject repeated controller manifest", rejectRepeatedManifest),
        ("reject missing experiment manifest CLI", rejectMissingManifestCLI),
        ("reject backend context mismatch", rejectBackendContextMismatch),
        ("reject live panel token mismatch", rejectLivePanelTokenMismatch),
        ("reject historical audit contamination", rejectHistoricalAuditContamination),
        ("verify structured experiment evidence", verifyStructuredExperimentEvidence),
        ("clear inherited flags on Return events", clearInheritedReturnFlags)
    ]

    static func authorization(_ stage: ExperimentStage) -> ExperimentAuthorization {
        ExperimentAuthorization(
            experimentID: "exp-\(stage.rawValue)", stage: stage,
            token: ExperimentAuthorizationTests.token(), targetPath: "/tmp",
            expectedBundleID: "com.liuzhon4.hop.panelhost", expectedProcessIdentifier: 42
        )
    }

    static func enforceAXCapabilities() throws {
        let log = NavigationAuditLog()
        var setterCount = 0
        let client = AXMutationClient(
            audit: log, context: ExperimentAuthorizationTests.context(),
            setter: { _, _, _ in setterCount += 1 }
        )
        let field = AXElementIdentity(element: AXUIElementCreateApplication(0))
        do {
            try client.writePath("/tmp", to: field, authorization: authorization(.goTo))
            throw TestFailure(description: "goTo cannot write AXValue")
        } catch ExperimentAuthorizationError.insufficientCapability {}
        try expectEqual(setterCount, 0, "wrong stage cannot call setter")
        try client.writePath("/tmp", to: field, authorization: authorization(.prepare))
        try client.focus(field: field, authorization: authorization(.prepare))
        try expectEqual(setterCount, 2, "prepare grants one write and one focus")
    }

    static func enforceEventCapabilities() throws {
        let poster = EventPosterSpy()
        let backend = CGEventBackend(
            audit: NavigationAuditLog(), poster: poster,
            context: ExperimentAuthorizationTests.context()
        )
        try backend.sendGoToShortcut(authorization: authorization(.goTo))
        try expectEqual(poster.goToCount, 1, "goTo posts once")
        do {
            _ = try backend.makeReturnEvents(authorization: authorization(.prepare))
            throw TestFailure(description: "prepare cannot create Return")
        } catch ExperimentAuthorizationError.insufficientCapability {}
        try expectEqual(poster.makeReturnCount, 0, "prepare cannot create Return events")
        do {
            try backend.sendGoToShortcut(authorization: nil)
            throw TestFailure(description: "missing authorization must deny")
        } catch ExperimentAuthorizationError.authorizationDenied {}
    }

    static func completeInspectStage() throws {
        let result = try runStage(.inspect)
        try expectEqual(result.outcome.state, .succeeded, "inspect stage")
        try expectEqual(result.outcome.goToPostCount, 0, "inspect has no goTo")
        try expect(result.auditEvents.isEmpty, "inspect has no mutation audit")
    }

    static func stopGoToBeforePreparation() throws {
        let result = try runStage(.goTo)
        try expectEqual(result.outcome.state, .succeeded, "goTo stage stops at boundary: \(result.outcome.reason)")
        try expectEqual(result.outcome.goToPostCount, 1, "one goTo")
        try expect(!result.auditEvents.contains { $0.mutation == .pathWrite || $0.mutation == .focus }, "goTo cannot write or focus")
        try expectEqual(result.outcome.returnDownAttemptCount, 0, "goTo cannot Return")
    }

    static func stopPrepareBeforeReturn() throws {
        let result = try runStage(.prepare)
        try expectEqual(result.outcome.state, .succeeded, "prepare stage stops before Return: \(result.outcome.reason)")
        try expect(result.auditEvents.contains { $0.phase == .confirmed && $0.mutation == .pathWrite }, "prepare writes once")
        try expect(result.auditEvents.contains { $0.phase == .confirmed && $0.mutation == .focus }, "prepare focuses once")
        try expectEqual(result.outcome.returnDownAttemptCount, 0, "prepare cannot Return")
    }

    static func allowOneConfirmStage() throws {
        let result = try runStage(.confirm)
        try expectEqual(result.outcome.state, .succeeded, "confirm stage: \(result.outcome.reason)")
        try expectEqual(result.outcome.returnDownPostCount, 1, "one Return down")
        try expectEqual(result.outcome.returnUpPostCount, 1, "one Return up")
    }

    static func rejectRepeatedManifest() throws {
        let fixture = try makeController(stage: .goTo)
        _ = try fixture.controller.run(manifest: fixture.manifest, context: fixture.context, nowUptime: 100.5)
        do {
            _ = try fixture.controller.run(manifest: fixture.manifest, context: fixture.context, nowUptime: 100.6)
            throw TestFailure(description: "reused manifest must fail")
        } catch ExperimentAuthorizationError.reusedManifest {}
        try expectEqual(fixture.poster.goToCount, 1, "reused manifest cannot post another goTo")
        try expectEqual(fixture.poster.downCount, 0, "reused manifest cannot post Return")
    }

    static func rejectMissingManifestCLI() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("manifest-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("result.json")
        let process = Process()
        process.executableURL = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("axprobe")
        process.arguments = [
            "panelhost-experiment", "--manifest",
            directory.appendingPathComponent("missing.json").path,
            "--output", output.path
        ]
        try process.run(); process.waitUntilExit()
        try expectEqual(Int(process.terminationStatus), 1, "missing manifest exit")
        let report = try JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [String: Any]
        try expect(!(report?["error"] as? String ?? "").isEmpty, "structured manifest error")
    }

    static func rejectBackendContextMismatch() throws {
        let poster = EventPosterSpy()
        var mismatched = ExperimentAuthorizationTests.context()
        mismatched.processIdentifier = 99
        let backend = CGEventBackend(
            audit: NavigationAuditLog(), poster: poster, context: mismatched
        )
        do {
            try backend.sendGoToShortcut(authorization: authorization(.goTo))
            throw TestFailure(description: "mismatched backend context must deny")
        } catch ExperimentAuthorizationError.processMismatch {}
        try expectEqual(poster.goToCount, 0, "mismatched context cannot post")
    }

    static func rejectLivePanelTokenMismatch() throws {
        let fixture = try makeController(stage: .confirm)
        var mismatched = fixture.manifest
        mismatched = ExperimentManifest(
            experimentID: mismatched.experimentID,
            stage: mismatched.stage,
            expectedBundleID: mismatched.expectedBundleID,
            expectedProcessIdentifier: mismatched.expectedProcessIdentifier,
            token: GenerationToken(
                hostInstanceID: "host-1", processIdentifier: 42,
                generation: 7, panelNonce: "manifest-other"
            ),
            targetPath: mismatched.targetPath,
            createdAtUptime: mismatched.createdAtUptime,
            expiresAtUptime: mismatched.expiresAtUptime,
            approvalRecord: "",
            statusFilePath: mismatched.statusFilePath
        )
        mismatched.approvalRecord = "user-approved:\(ManifestExperimentAuthorizing.digest(mismatched))"
        let context = ExperimentAuthorizationContext(
            bundleIdentifier: mismatched.expectedBundleID,
            processIdentifier: mismatched.expectedProcessIdentifier,
            token: mismatched.token,
            targetPath: mismatched.targetPath
        )
        let result = try fixture.controller.run(manifest: mismatched, context: context, nowUptime: 100.5)
        try expectEqual(result.outcome.state, .aborted, "live token mismatch must abort")
        try expectEqual(fixture.poster.goToCount, 0, "live token mismatch cannot post goTo")
        try expectEqual(fixture.poster.downCount, 0, "live token mismatch cannot post Return")
    }

    static func rejectHistoricalAuditContamination() throws {
        var setterCalls = 0
        let fixture = try makeController(stage: .prepare, setter: { _, _, _ in
            setterCalls += 1
            if setterCalls > 1 { throw ExperimentAuthorizationError.insufficientCapability }
        })
        _ = try fixture.controller.run(manifest: fixture.manifest, context: fixture.context, nowUptime: 100.5)
        var second = fixture.manifest
        second = ExperimentManifest(
            experimentID: "exp-controller-prepare-2",
            stage: .prepare,
            expectedBundleID: fixture.manifest.expectedBundleID,
            expectedProcessIdentifier: fixture.manifest.expectedProcessIdentifier,
            token: fixture.manifest.token,
            targetPath: fixture.manifest.targetPath,
            createdAtUptime: fixture.manifest.createdAtUptime,
            expiresAtUptime: fixture.manifest.expiresAtUptime,
            approvalRecord: "",
            statusFilePath: fixture.manifest.statusFilePath
        )
        second.approvalRecord = "user-approved:\(ManifestExperimentAuthorizing.digest(second))"
        let result = try fixture.controller.run(manifest: second, context: fixture.context, nowUptime: 100.6)
        try expectEqual(result.outcome.state, .unverified, "historical confirmed writes cannot prove current success")
        try expect(!result.auditEvents.contains { $0.phase == .confirmed && $0.mutation == .pathWrite }, "current failed write has no confirmed event")
    }

    static func verifyStructuredExperimentEvidence() throws {
        let result = try runStage(.goTo)
        try expect(!result.experimentID.isEmpty, "experiment ID")
        try expect(!result.manifestDigest.isEmpty, "manifest digest")
        try expectEqual(result.authorizedToken, result.actualToken, "authorized and actual token binding")
        let expectedTarget = URL(fileURLWithPath: "/tmp").standardizedFileURL.resolvingSymlinksInPath().path
        try expectEqual(result.canonicalTarget, expectedTarget, "fixed canonical target")
        try expectEqual(result.statusEvidence.count, 2, "two status evidence samples")
        try expectEqual(result.goToWindowCount, 1, "one GoToWindow")
        try expectEqual(result.pathFieldCount, 1, "one PathTextField")
        try expectEqual(result.panelIdentityMatches, true, "panel identity matches")
        try expect(result.selectedPaths.isEmpty, "no selected file")
    }

    static func clearInheritedReturnFlags() throws {
        let poster = SystemCGEventPoster()
        let events = try poster.makeReturnEvents()
        guard let pair = poster.returnEvents[events.id] else {
            throw TestFailure(description: "Return events are not retained for posting")
        }
        try expectEqual(pair.down.flags.rawValue, 0, "Return keyDown must not inherit Cmd-Shift from GoTo")
        try expectEqual(pair.up.flags.rawValue, 0, "Return keyUp must not inherit Cmd-Shift from GoTo")
    }

    static func runStage(_ stage: ExperimentStage) throws -> ExperimentResult {
        let fixture = try makeController(stage: stage)
        return try fixture.controller.run(manifest: fixture.manifest, context: fixture.context, nowUptime: 100.5)
    }

    static func makeController(
        stage: ExperimentStage,
        setter: AXMutationClient.Setter? = nil
    ) throws -> (controller: PanelHostExperimentController, manifest: ExperimentManifest, context: ExperimentAuthorizationContext, poster: EventPosterSpy) {
        let (fake, _, directory) = try SystemNavigationDriverReadTests.makeFixture()
        let statusURL = directory.appendingPathComponent("status.json")
        var initialStatus = SystemNavigationDriverReadTests.validStatus()
        initialStatus.directoryPath = "/start"
        try JSONEncoder().encode(initialStatus).write(to: statusURL)
        let poster = EventPosterSpy()
        var currentDirectory = "/start"
        var sequence: UInt64 = 0
        poster.upHook = {
            currentDirectory = "/tmp"
            fake.sheets = []
        }
        let statusProvider = {
            sequence += 1
            var status = SystemNavigationDriverReadTests.validStatus()
            status.directoryPath = currentDirectory
            status.writeSequence = sequence
            status.updatedAtUptime = ProcessInfo.processInfo.systemUptime
            return status
        }
        let context = ExperimentAuthorizationContext(
            bundleIdentifier: "com.liuzhon4.hop.panelhost",
            processIdentifier: 42,
            token: ExperimentAuthorizationTests.token(),
            targetPath: "/tmp"
        )
        let controller = PanelHostExperimentController(
            reader: fake,
            statusURL: statusURL,
            targetPath: "/tmp",
            makeAudit: { NavigationAuditLog() },
            setter: setter ?? { _, _, _ in },
            poster: poster,
            authorizer: ManifestExperimentAuthorizing(),
            safetyStore: directory,
            hostContextProvider: {
                NavigationHostContext(
                    isTrusted: true, frontmostProcessIdentifier: 42,
                    bundleIdentifier: "com.liuzhon4.hop.panelhost", isSecureInput: false
                )
            },
            statusProvider: statusProvider
        )
        var manifest = ExperimentManifest(
            experimentID: "exp-controller-\(stage.rawValue)",
            stage: stage,
            expectedBundleID: "com.liuzhon4.hop.panelhost",
            expectedProcessIdentifier: 42,
            token: ExperimentAuthorizationTests.token(),
            targetPath: "/tmp",
            createdAtUptime: 100,
            expiresAtUptime: 101,
            approvalRecord: "",
            statusFilePath: statusURL.path
        )
        manifest.approvalRecord = "user-approved:\(ManifestExperimentAuthorizing.digest(manifest))"
        return (controller, manifest, context, poster)
    }
}
