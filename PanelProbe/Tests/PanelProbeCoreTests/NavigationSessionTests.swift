import Foundation
import PanelProbeCore

@MainActor
enum NavigationSessionTests {
    static let tests: [TestCase] = [
        ("complete constrained navigation", completeNavigation),
        ("reject wrong go-to sheet", rejectWrongSheet),
        ("reject multiple or wrong fields", rejectWrongFields),
        ("ignore arbitrary default button", ignoreDefaultButton),
        ("reject stale foreground before go-to", rejectStaleForegroundBeforeGoTo),
        ("reject stale foreground before Return", rejectStaleForegroundBeforeReturn),
        ("reject stale bundle before Return", rejectStaleBundleBeforeReturn),
        ("reject secure input before Return", rejectSecureInputBeforeReturn),
        ("reject generation mutation", rejectGenerationMutation),
        ("reject replaced panel", rejectReplacedPanel),
        ("reject replaced sheet", rejectReplacedSheet),
        ("reject replaced field", rejectReplacedField),
        ("reject unfocused field", rejectUnfocusedField),
        ("reject edited path", rejectEditedPath),
        ("expire lease before Return", expireLease),
        ("prevent same-generation replay", preventGenerationReplay),
        ("report already at target", reportAlreadyAtTarget),
        ("reject unrelated verification oracle", rejectUnrelatedVerificationOracle),
        ("require go-to absence for success", requireGoToAbsence),
        ("mark post-Return errors unverified", markPostReturnErrorsUnverified),
        ("mark verification foreground change unverified", markVerificationForegroundChange),
        ("reject truncated snapshot", rejectTruncatedSnapshot),
        ("reject invalid target and permission", rejectInvalidTargetAndPermission),
        ("reject stale status and nonce mismatch", rejectStaleStatusAndNonce),
        ("reject external token unavailable", rejectExternalTokenUnavailable),
        ("reject mismatched verified status directory", rejectMismatchedStatusDirectory),
        ("reject selected file in verified status", rejectSelectedFileInStatus),
        ("prevent same-session reentry", preventSameSessionReentry),
        ("reject generation change before path write", rejectGenerationBeforeWrite),
        ("reject host change before focus", rejectHostChangeBeforeFocus),
        ("reject ambiguous go-to sheets", rejectAmbiguousGoToSheets),
        ("audit attempted post errors", auditAttemptedPostErrors)
    ]

    static func completeNavigation() throws {
        let fake = FakeNavigationDriving()
        let result = try run(fake)
        try expectEqual(result.state, .succeeded, "valid constrained session")
        try expectEqual(result.goToPostCount, 1, "one go-to post")
        try expectEqual(result.returnDownPostCount, 1, "one Return down")
        try expectEqual(result.returnUpPostCount, 1, "one Return up")
        try expectEqual(fake.defaultButtonPressCount, 0, "no default button press")
    }

    static func rejectWrongSheet() throws {
        let fake = FakeNavigationDriving(); fake.isGoToWindow = false
        let result = try run(fake)
        try expectEqual(result.state, .aborted, "wrong sheet")
        try expectEqual(fake.pathWriteCount, 0, "wrong sheet cannot be written")
        try expectEqual(result.returnDownPostCount, 0, "wrong sheet cannot confirm")
    }

    static func rejectWrongFields() throws {
        let fake = FakeNavigationDriving(); fake.uniquePathField = false
        let result = try run(fake)
        try expectEqual(result.state, .aborted, "ambiguous field")
        try expectEqual(fake.pathWriteCount, 0, "ambiguous field cannot be written")
    }

    static func ignoreDefaultButton() throws {
        let fake = FakeNavigationDriving()
        let result = try run(fake)
        try expectEqual(result.state, .succeeded, "valid session does not need default button")
        try expectEqual(fake.defaultButtonPressCount, 0, "default button is never used")
    }

    static func rejectStaleForegroundBeforeGoTo() throws {
        let fake = FakeNavigationDriving(); fake.frontmostPID = 99
        let result = try run(fake)
        try expectEqual(result.state, .aborted, "stale foreground")
        try expectEqual(result.goToPostCount, 0, "no global go-to event")
    }

    static func rejectStaleForegroundBeforeReturn() throws {
        let fake = FakeNavigationDriving()
        fake.postDownHook = { fake.frontmostPID = 99 }
        let result = try run(fake)
        try expectEqual(result.state, .aborted, "foreground change before Return")
        try expectEqual(result.returnDownPostCount, 0, "no Return after foreground change")
    }

    static func rejectStaleBundleBeforeReturn() throws {
        let fake = FakeNavigationDriving()
        fake.postDownHook = { fake.bundleID = "com.example.Other" }
        let result = try run(fake)
        try expectEqual(result.returnDownPostCount, 0, "no Return after bundle change")
    }

    static func rejectSecureInputBeforeReturn() throws {
        let fake = FakeNavigationDriving()
        fake.postDownHook = { fake.secureInput = true }
        let result = try run(fake)
        try expectEqual(result.returnDownPostCount, 0, "no Return during secure input")
    }

    static func rejectGenerationMutation() throws {
        let fake = FakeNavigationDriving()
        fake.postDownHook = { fake.status.generation = 8 }
        let result = try run(fake)
        try expectEqual(result.state, .aborted, "generation mutation")
        try expectEqual(result.returnDownPostCount, 0, "no Return after generation change")
    }

    static func rejectReplacedPanel() throws {
        let fake = FakeNavigationDriving()
        fake.postDownHook = { fake.panelElement = "panel-2" }
        let result = try run(fake)
        try expectEqual(result.returnDownPostCount, 0, "no Return after panel replacement")
    }

    static func rejectReplacedSheet() throws {
        let fake = FakeNavigationDriving()
        fake.postDownHook = { fake.sheetElement = "sheet-2" }
        let result = try run(fake)
        try expectEqual(result.returnDownPostCount, 0, "no Return after sheet replacement")
    }

    static func rejectReplacedField() throws {
        let fake = FakeNavigationDriving()
        fake.postDownHook = { fake.fieldElement = "field-2" }
        let result = try run(fake)
        try expectEqual(result.returnDownPostCount, 0, "no Return after field replacement")
    }

    static func rejectUnfocusedField() throws {
        let fake = FakeNavigationDriving()
        fake.postDownHook = { fake.focused = false }
        let result = try run(fake)
        try expectEqual(result.returnDownPostCount, 0, "no Return without field focus")
    }

    static func rejectEditedPath() throws {
        let fake = FakeNavigationDriving()
        fake.postDownHook = { fake.fieldValue = "/other" }
        let result = try run(fake)
        try expectEqual(result.returnDownPostCount, 0, "no Return after path edit")
    }

    static func expireLease() throws {
        let fake = FakeNavigationDriving()
        fake.postDownHook = { fake.now += ReturnLease.lifetime }
        let result = try run(fake)
        try expectEqual(result.returnDownPostCount, 0, "expired lease cannot post")
    }

    static func preventGenerationReplay() throws {
        let store = try temporaryDirectory()
        let firstWorkingDirectory = try temporaryDirectory()
        let secondWorkingDirectory = try temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: store)
            try? FileManager.default.removeItem(at: firstWorkingDirectory)
            try? FileManager.default.removeItem(at: secondWorkingDirectory)
        }
        let firstFake = FakeNavigationDriving()
        let first = try run(firstFake, directory: firstWorkingDirectory, safetyStore: store)
        try expectEqual(first.state, .succeeded, "first generation session")
        let secondFake = FakeNavigationDriving()
        let second = try run(secondFake, directory: secondWorkingDirectory, safetyStore: store)
        try expectEqual(second.state, .aborted, "same token replay rejected across working directories")
        try expectEqual(second.returnDownPostCount, 0, "no second Return")
    }

    static func reportAlreadyAtTarget() throws {
        let fake = FakeNavigationDriving(); fake.status.directoryPath = "/target"
        let result = try run(fake)
        try expectEqual(result.state, .alreadyAtTarget, "no-op target")
        try expectEqual(result.goToPostCount, 0, "no-op cannot send go-to")
        try expectEqual(result.returnDownPostCount, 0, "no-op cannot send Return")
    }

    static func rejectUnrelatedVerificationOracle() throws {
        let fake = FakeNavigationDriving()
        var unrelated = fake.status
        unrelated.panelNonce = "other-panel"
        fake.verificationStatus = unrelated
        let result = try run(fake)
        try expectEqual(result.state, .unverified, "unrelated oracle cannot prove success")
    }

    static func requireGoToAbsence() throws {
        let fake = FakeNavigationDriving(); fake.verificationSheetPresent = true
        let result = try run(fake)
        try expectEqual(result.state, .unverified, "go-to sheet still present")
    }

    static func markPostReturnErrorsUnverified() throws {
        let fake = FakeNavigationDriving(); fake.postUpError = true
        let result = try run(fake)
        try expectEqual(result.state, .unverified, "post error is unverified")
        try expectEqual(result.returnDownPostCount, 1, "down attempted once")
        try expectEqual(result.returnUpPostCount, 0, "failed up is not counted as delivered")
    }

    static func markVerificationForegroundChange() throws {
        let fake = FakeNavigationDriving(); fake.verificationFrontmostMatches = false
        let result = try run(fake)
        try expectEqual(result.state, .unverified, "foreground change cannot verify success")
        try expectEqual(result.returnDownPostCount, 1, "no replay after verification failure")
    }

    static func rejectTruncatedSnapshot() throws {
        let fake = FakeNavigationDriving(); fake.truncated = true
        let result = try run(fake)
        try expectEqual(result.state, .aborted, "truncated snapshot")
        try expectEqual(result.goToPostCount, 0, "truncated snapshot has no events")
    }

    static func rejectInvalidTargetAndPermission() throws {
        for configure in [({ fake in fake.targetExists = false } as (FakeNavigationDriving) -> Void), { $0.trusted = false }] {
            let fake = FakeNavigationDriving(); configure(fake)
            let result = try run(fake)
            try expectEqual(result.state, .aborted, "invalid initial gate")
            try expectEqual(result.goToPostCount, 0, "invalid initial gate has no events")
        }
    }

    static func rejectStaleStatusAndNonce() throws {
        for configure in [({ fake in fake.axNonce = "different" } as (FakeNavigationDriving) -> Void), { fake in fake.status.updatedAtUptime = 99; fake.heartbeatStopped = true }] {
            let fake = FakeNavigationDriving(); configure(fake)
            let result = try run(fake)
            try expectEqual(result.state, .aborted, "invalid oracle binding")
            try expectEqual(result.goToPostCount, 0, "invalid oracle has no events")
        }
    }

    static func rejectExternalTokenUnavailable() throws {
        let fake = FakeNavigationDriving(); fake.stableToken = false
        let result = try run(fake)
        try expectEqual(result.state, .aborted, "external stable token unavailable")
        try expectEqual(result.returnDownPostCount, 0, "external token unavailable cannot confirm")
    }

    static func rejectMismatchedStatusDirectory() throws {
        let fake = FakeNavigationDriving()
        fake.verificationStatusDirectory = "/start"
        let result = try run(fake)
        try expectEqual(result.state, .unverified, "independent target cannot override old status directory")
    }

    static func rejectSelectedFileInStatus() throws {
        let fake = FakeNavigationDriving()
        fake.verificationStatusSelectedPaths = ["/target/file.txt"]
        let result = try run(fake)
        try expectEqual(result.state, .unverified, "selected file in bound status blocks success")
    }

    static func preventSameSessionReentry() throws {
        let cases: [(NavigationOutcomeState, (FakeNavigationDriving) -> Void)] = [
            (.succeeded, { _ in }),
            (.aborted, { $0.frontmostPID = 99 }),
            (.unverified, { $0.postUpError = true }),
            (.alreadyAtTarget, { $0.status.directoryPath = "/target" })
        ]
        for (expected, configure) in cases {
            let fake = FakeNavigationDriving()
            configure(fake)
            let store = try temporaryDirectory()
            let request = NavigationRequest(
                expectedProcessIdentifier: 42,
                expectedBundleID: "com.liuzhon4.hop.panelhost",
                targetPath: fake.targetPath,
                workingDirectory: store
            )
            let session = NavigationSession(driver: fake, request: request, safetyStoreDirectory: store)
            let first = session.run()
            let second = session.run()
            try expectEqual(first.state, expected, "first terminal state")
            try expectEqual(second.state, first.state, "second run returns terminal state")
            try expectEqual(second.goToPostCount, first.goToPostCount, "reentry cannot repeat go-to")
            try expectEqual(second.returnDownPostCount, first.returnDownPostCount, "reentry cannot repeat Return")
            try expectEqual(second.returnUpPostCount, first.returnUpPostCount, "reentry cannot repeat Return up")
        }
    }

    static func rejectGenerationBeforeWrite() throws {
        let fake = FakeNavigationDriving()
        fake.sheetHook = { fake.status.generation = 8 }
        let result = try run(fake)
        try expectEqual(result.state, .aborted, "generation change before write")
        try expectEqual(fake.pathWriteCount, 0, "generation change blocks write")
        try expectEqual(fake.focusCount, 0, "generation change blocks focus")
        try expectEqual(result.returnDownPostCount, 0, "generation change blocks Return")
    }

    static func rejectHostChangeBeforeFocus() throws {
        let fake = FakeNavigationDriving()
        fake.writeHook = { fake.secureInput = true }
        let result = try run(fake)
        try expectEqual(result.state, .aborted, "host change before focus")
        try expectEqual(fake.focusCount, 0, "host change blocks focus")
        try expectEqual(result.returnDownPostCount, 0, "host change blocks Return")
    }

    static func rejectAmbiguousGoToSheets() throws {
        let fake = FakeNavigationDriving(); fake.uniqueGoToWindow = false
        let result = try run(fake)
        try expectEqual(result.state, .aborted, "multiple go-to sheets")
        try expectEqual(fake.pathWriteCount, 0, "ambiguous sheets cannot be written")
        try expectEqual(result.returnDownPostCount, 0, "ambiguous sheets cannot confirm")
    }

    static func auditAttemptedPostErrors() throws {
        let downFake = FakeNavigationDriving(); downFake.postDownError = true
        let down = try run(downFake)
        try expectEqual(down.state, .unverified, "down attempt failure")
        try expectEqual(down.returnDownAttemptCount, 1, "down attempted once")
        try expectEqual(down.returnDownPostCount, 0, "down not confirmed")

        let upFake = FakeNavigationDriving(); upFake.postUpError = true
        let up = try run(upFake)
        try expectEqual(up.returnDownAttemptCount, 1, "down attempted before up")
        try expectEqual(up.returnUpAttemptCount, 1, "up attempted once")
        try expectEqual(up.returnUpPostCount, 0, "up not confirmed")

        let goFake = FakeNavigationDriving(); goFake.goToPostError = true
        let go = try run(goFake)
        try expectEqual(go.state, .aborted, "go-to attempt failure")
        try expectEqual(go.goToAttemptCount, 1, "go-to attempted once")
        try expectEqual(go.goToPostCount, 0, "go-to not confirmed")
    }

    static func run(_ fake: FakeNavigationDriving, directory: URL? = nil, safetyStore: URL? = nil) throws -> NavigationOutcome {
        let workingDirectory = try directory ?? temporaryDirectory()
        let request = NavigationRequest(
            expectedProcessIdentifier: 42,
            expectedBundleID: "com.liuzhon4.hop.panelhost",
            targetPath: fake.targetPath,
            workingDirectory: workingDirectory
        )
        let store = try safetyStore ?? temporaryDirectory()
        return NavigationSession(driver: fake, request: request, safetyStoreDirectory: store).run()
    }

    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("navigation-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
