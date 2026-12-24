import Foundation
@testable import PanelProbeCore

@MainActor
enum ExperimentAuthorizationTests {
    static let tests: [TestCase] = [
        ("authorize exact PanelHost manifest", authorizeExactManifest),
        ("reject wrong bundle and PID", rejectWrongBundleAndPID),
        ("reject wrong generation and nonce", rejectWrongToken),
        ("reject wrong target and stage", rejectWrongTargetAndStage),
        ("reject expired and missing approval", rejectExpiredAndMissingApproval),
        ("reject reused manifest", rejectReusedManifest),
        ("reject cross-stage privilege escalation", rejectCrossStageEscalation),
        ("deny authorization by default", denyByDefault),
        ("reject replay across authorizers and processes", rejectReplayAcrossAuthorizersAndProcesses),
        ("reject repeated mutation consumption", rejectRepeatedMutationConsumption),
        ("reject direct Return without token record", rejectDirectReturnWithoutTokenRecord),
        ("freeze canonical target at authorization", freezeCanonicalTarget)
    ]

    static func token() -> GenerationToken {
        GenerationToken(hostInstanceID: "host-1", processIdentifier: 42, generation: 7, panelNonce: "nonce-1")
    }

    static func manifest(stage: ExperimentStage = .goTo, experimentID: String = "exp-1") -> ExperimentManifest {
        var manifest = ExperimentManifest(
            experimentID: experimentID,
            stage: stage,
            expectedBundleID: "com.liuzhon4.hop.panelhost",
            expectedProcessIdentifier: 42,
            token: token(),
            targetPath: "/tmp",
            createdAtUptime: 100,
            expiresAtUptime: 101,
            approvalRecord: "",
            statusFilePath: ""
        )
        manifest.approvalRecord = "user-approved:\(ManifestExperimentAuthorizing.digest(manifest))"
        return manifest
    }

    static func context() -> ExperimentAuthorizationContext {
        ExperimentAuthorizationContext(
            bundleIdentifier: "com.liuzhon4.hop.panelhost",
            processIdentifier: 42,
            token: token(),
            targetPath: "/tmp"
        )
    }

    static func authorizeExactManifest() throws {
        let authorizer = try makeAuthorizer()
        let authorization = try authorizer.authorize(
            manifest: manifest(), stage: .goTo, context: context(), nowUptime: 100.5
        )
        try expectEqual(authorization.experimentID, "exp-1", "experiment identity")
        try authorization.require(.goTo)
        do {
            try authorization.require(.pathWrite)
            throw TestFailure(description: "goTo cannot write path")
        } catch ExperimentAuthorizationError.insufficientCapability {}
    }

    static func rejectWrongBundleAndPID() throws {
        for mutate in [
            { (context: inout ExperimentAuthorizationContext) in context.bundleIdentifier = "com.example.Other" },
            { $0.processIdentifier = 99 }
        ] {
            var context = self.context(); mutate(&context)
            try expectAuthorizationFailure(context: context)
        }
    }

    static func rejectWrongToken() throws {
        var context = self.context()
        context.token = GenerationToken(
            hostInstanceID: "host-exp", processIdentifier: 42, generation: 8, panelNonce: "nonce-exp"
        )
        try expectAuthorizationFailure(context: context)
        context.token = GenerationToken(
            hostInstanceID: "host-exp", processIdentifier: 42, generation: 7, panelNonce: "other"
        )
        try expectAuthorizationFailure(context: context)
    }

    static func rejectWrongTargetAndStage() throws {
        var context = self.context(); context.targetPath = "/Users"
        try expectAuthorizationFailure(context: context)
        do {
            _ = try makeAuthorizer().authorize(
                manifest: manifest(stage: .goTo), stage: .prepare,
                context: self.context(), nowUptime: 100.5
            )
            throw TestFailure(description: "stage mismatch must fail")
        } catch ExperimentAuthorizationError.stageMismatch {}
    }

    static func rejectExpiredAndMissingApproval() throws {
        do {
            _ = try makeAuthorizer().authorize(
                manifest: manifest(), stage: .goTo, context: context(), nowUptime: 101
            )
            throw TestFailure(description: "expired manifest must fail")
        } catch ExperimentAuthorizationError.expired {}
        var missing = manifest()
        missing.approvalRecord = ""
        do {
            _ = try makeAuthorizer().authorize(
                manifest: missing, stage: .goTo, context: context(), nowUptime: 100.5
            )
            throw TestFailure(description: "missing approval must fail")
        } catch ExperimentAuthorizationError.missingApproval {}
    }

    static func rejectReusedManifest() throws {
        let authorizer = try makeAuthorizer()
        _ = try authorizer.authorize(
            manifest: manifest(), stage: .goTo, context: context(), nowUptime: 100.5
        )
        do {
            _ = try authorizer.authorize(
                manifest: manifest(), stage: .goTo, context: context(), nowUptime: 100.6
            )
            throw TestFailure(description: "reused manifest must fail")
        } catch ExperimentAuthorizationError.reusedManifest {}
    }

    static func rejectCrossStageEscalation() throws {
        let authorizer = try makeAuthorizer()
        let goTo = try authorizer.authorize(
            manifest: manifest(stage: .goTo), stage: .goTo, context: context(), nowUptime: 100.5
        )
        do {
            try goTo.require(.returnDown)
            throw TestFailure(description: "goTo cannot confirm Return")
        } catch ExperimentAuthorizationError.insufficientCapability {}
        let prepare = try authorizer.authorize(
            manifest: manifest(stage: .prepare, experimentID: "exp-2"), stage: .prepare,
            context: context(), nowUptime: 100.5
        )
        try prepare.require(.pathWrite)
        try prepare.require(.focus)
        do {
            try prepare.require(.returnUp)
            throw TestFailure(description: "prepare cannot create or post Return")
        } catch ExperimentAuthorizationError.insufficientCapability {}
    }

    static func denyByDefault() throws {
        do {
            _ = try DenyAllExperimentAuthorization().authorize(
                manifest: manifest(), stage: .goTo, context: context(), nowUptime: 100.5
            )
            throw TestFailure(description: "default authorization must deny")
        } catch ExperimentAuthorizationError.authorizationDenied {}
    }

    static func expectAuthorizationFailure(context: ExperimentAuthorizationContext) throws {
        do {
            _ = try makeAuthorizer().authorize(
                manifest: manifest(), stage: .goTo, context: context, nowUptime: 100.5
            )
            throw TestFailure(description: "invalid authorization context must fail")
        } catch is ExperimentAuthorizationError {}
    }

    static func rejectRepeatedMutationConsumption() throws {
        let authorization = try makeAuthorizer().authorize(
            manifest: manifest(stage: .confirm), stage: .confirm,
            context: context(), nowUptime: 100.5
        )
        try authorization.consume(.goTo, context: context())
        do {
            try authorization.consume(.goTo, context: context())
            throw TestFailure(description: "same authorization cannot consume goTo twice")
        } catch ExperimentAuthorizationError.reusedMutation {}
    }

    static func rejectDirectReturnWithoutTokenRecord() throws {
        let authorization = try makeAuthorizer().authorize(
            manifest: manifest(stage: .confirm), stage: .confirm,
            context: context(), nowUptime: 100.5
        )
        let poster = EventPosterSpy()
        let backend = CGEventBackend(
            audit: NavigationAuditLog(), poster: poster,
            context: context(), safetyStore: try LedgerTests.temporaryDirectory()
        )
        do {
            try backend.postReturnDown(NavigationReturnEvents(), authorization: authorization)
            throw TestFailure(description: "direct Return without persistent token must fail")
        } catch ExperimentAuthorizationError.authorizationDenied {}
        try expectEqual(poster.downCount, 0, "no direct Return without persistent token")
    }

    static func freezeCanonicalTarget() throws {
        let root = try LedgerTests.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let realA = root.appendingPathComponent("real-a", isDirectory: true)
        let realB = root.appendingPathComponent("real-b", isDirectory: true)
        let link = root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createDirectory(at: realA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: realB, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realA)
        var approved = manifest(stage: .confirm)
        approved = ExperimentManifest(
            experimentID: approved.experimentID,
            stage: approved.stage,
            expectedBundleID: approved.expectedBundleID,
            expectedProcessIdentifier: approved.expectedProcessIdentifier,
            token: approved.token,
            targetPath: link.path,
            createdAtUptime: approved.createdAtUptime,
            expiresAtUptime: approved.expiresAtUptime,
            approvalRecord: "",
            statusFilePath: approved.statusFilePath
        )
        approved.approvalRecord = "user-approved:\(ManifestExperimentAuthorizing.digest(approved))"
        var context = self.context(); context.targetPath = link.path
        let authorization = try makeAuthorizer().authorize(
            manifest: approved, stage: .confirm, context: context, nowUptime: 100.5
        )
        try expectEqual(authorization.targetPath, realA.path, "canonical target fixed at authorization")
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realB)
        var swapped = context
        swapped.targetPath = link.path
        do {
            try authorization.require(swapped)
            throw TestFailure(description: "swapped symlink must not change approved target")
        } catch ExperimentAuthorizationError.targetMismatch {}
    }

    static func rejectReplayAcrossAuthorizersAndProcesses() throws {
        let directory = try LedgerTests.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = ManifestExperimentAuthorizing(directory: directory)
        _ = try first.authorize(manifest: manifest(), stage: .goTo, context: context(), nowUptime: 100.5)
        do {
            _ = try ManifestExperimentAuthorizing(directory: directory).authorize(
                manifest: manifest(), stage: .goTo, context: context(), nowUptime: 100.6
            )
            throw TestFailure(description: "second authorizer must reject persisted replay")
        } catch ExperimentAuthorizationError.reusedManifest {}

        let executable = Bundle.main.executableURL!
        let processManifest = manifest(experimentID: "exp-process")
        let manifestJSON = String(data: try JSONEncoder().encode(processManifest), encoding: .utf8)!
        let one = Process(), two = Process()
        for process in [one, two] {
            process.executableURL = executable
            process.arguments = ["--manifest-authorizer-child", directory.path, manifestJSON]
        }
        try one.run(); try two.run()
        one.waitUntilExit(); two.waitUntilExit()
        try expectEqual(Int(one.terminationStatus) + Int(two.terminationStatus), 10, "only one process may consume manifest")
    }

    static func makeAuthorizer() throws -> ManifestExperimentAuthorizing {
        ManifestExperimentAuthorizing(directory: try LedgerTests.temporaryDirectory())
    }

    static func runChildIfRequested() {
        guard CommandLine.arguments.count == 4,
              CommandLine.arguments[1] == "--manifest-authorizer-child" else { return }
        do {
            let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            let manifest = try JSONDecoder().decode(
                ExperimentManifest.self, from: Data(CommandLine.arguments[3].utf8)
            )
            let context = ExperimentAuthorizationContext(
                bundleIdentifier: manifest.expectedBundleID,
                processIdentifier: manifest.expectedProcessIdentifier,
                token: manifest.token,
                targetPath: manifest.targetPath
            )
            _ = try ManifestExperimentAuthorizing(directory: directory).authorize(
                manifest: manifest, stage: manifest.stage, context: context, nowUptime: 100.5
            )
            exit(0)
        } catch ExperimentAuthorizationError.reusedManifest {
            exit(10)
        } catch {
            fputs("manifest child error: \(error)\n", stderr)
            exit(20)
        }
    }
}
