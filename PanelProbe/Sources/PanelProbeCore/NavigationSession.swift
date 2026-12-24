import Foundation

public final class NavigationSession<D: NavigationDriving> {
    private let driver: D
    private let request: NavigationRequest
    private let safetyStoreDirectory: URL
    private let authorizedToken: GenerationToken?
    private let leaseIssuer = ReturnLeaseIssuer()
    private var terminalOutcome: NavigationOutcome?

    public init(
        driver: D,
        request: NavigationRequest,
        safetyStoreDirectory: URL = SafetyStore.defaultDirectory,
        authorizedToken: GenerationToken? = nil
    ) {
        self.driver = driver
        self.request = request
        self.safetyStoreDirectory = safetyStoreDirectory
        self.authorizedToken = authorizedToken
    }

    public func run() -> NavigationOutcome {
        if let terminalOutcome { return terminalOutcome }
        let result = perform()
        terminalOutcome = result
        return result
    }

    private func perform() -> NavigationOutcome {
        var goToCount = 0
        var returnDownCount = 0
        var returnUpCount = 0
        var goToAttemptCount = 0
        var returnDownAttemptCount = 0
        var returnUpAttemptCount = 0
        var returnAttempted = false

        do {
            try SafetyStore.prepare(safetyStoreDirectory)
            let lock = try CrossProcessNavigationLock.acquire(directory: safetyStoreDirectory)
            defer { lock.close() }
            try requireHost()
            let initialPanel = try validPanel(previousWriteSequence: nil, expectedHost: nil, expectedGeneration: nil)
            let token = try OracleStatusValidator.validate(
                status: initialPanel.status,
                panelNonce: initialPanel.axPanelNonce,
                expectedPID: request.expectedProcessIdentifier,
                hostInstanceID: initialPanel.status.hostInstanceID,
                generation: initialPanel.status.generation,
                previousWriteSequence: nil,
                nowUptime: driver.nowUptime(),
                maximumAge: 0.5
            )
            if let authorizedToken, authorizedToken != token {
                throw NavigationError.invalidEvidence("authorized token does not match live panel")
            }
            if canonical(initialPanel.status.directoryPath) == canonical(request.targetPath) {
                return outcome(.alreadyAtTarget, "target directory already active", goToCount, returnDownCount, returnUpCount, goToAttemptCount, returnDownAttemptCount, returnUpAttemptCount)
            }

            try requireHost()
            goToAttemptCount += 1
            try driver.sendGoToShortcut()
            goToCount += 1
            let initialSheet = try validSheet(panel: initialPanel.element)

            try requireHost()
            let preWritePanel = try validPanel(
                previousWriteSequence: initialPanel.status.writeSequence,
                expectedHost: token.hostInstanceID,
                expectedGeneration: token.generation
            )
            guard preWritePanel.element == initialPanel.element else {
                throw NavigationError.invalidEvidence("panel changed before path write")
            }
            try driver.writePath(request.targetPath, to: initialSheet.field)
            guard try driver.readPath(field: initialSheet.field) == request.targetPath else {
                throw NavigationError.invalidEvidence("path readback mismatch")
            }

            try requireHost()
            let preFocusPanel = try validPanel(
                previousWriteSequence: preWritePanel.status.writeSequence,
                expectedHost: token.hostInstanceID,
                expectedGeneration: token.generation
            )
            guard preFocusPanel.element == initialPanel.element else {
                throw NavigationError.invalidEvidence("panel changed before focus")
            }
            try driver.focus(field: initialSheet.field)
            guard try driver.isFocused(field: initialSheet.field) else {
                throw NavigationError.invalidEvidence("field did not accept focus")
            }

            var lease = try leaseIssuer.issue(token: token, nowUptime: driver.nowUptime())
            let events = try driver.makeReturnEvents()

            try requireHost()
            let finalPanel = try validPanel(
                previousWriteSequence: preFocusPanel.status.writeSequence,
                expectedHost: token.hostInstanceID,
                expectedGeneration: token.generation
            )
            let finalToken = try OracleStatusValidator.validate(
                status: finalPanel.status,
                panelNonce: finalPanel.axPanelNonce,
                expectedPID: request.expectedProcessIdentifier,
                hostInstanceID: token.hostInstanceID,
                generation: token.generation,
                previousWriteSequence: preFocusPanel.status.writeSequence,
                nowUptime: driver.nowUptime(),
                maximumAge: 0.5
            )
            guard finalToken == token, finalPanel.element == initialPanel.element else {
                throw NavigationError.invalidEvidence("panel identity or generation changed")
            }
            let finalSheet = try validSheet(panel: finalPanel.element)
            guard finalSheet.sheet == initialSheet.sheet,
                  finalSheet.field == initialSheet.field else {
                throw NavigationError.invalidEvidence("go-to sheet or field identity changed")
            }
            guard try driver.isFocused(field: finalSheet.field),
                  try driver.readPath(field: finalSheet.field) == request.targetPath else {
                throw NavigationError.invalidEvidence("final focus or path mismatch")
            }

            _ = try lease.consume(nowUptime: driver.nowUptime())
            guard try GenerationTokenLedger(directory: safetyStoreDirectory).consumeIfAbsent(token) else {
                throw NavigationError.invalidEvidence("generation token already consumed")
            }

            returnAttempted = true
            returnDownAttemptCount += 1
            try driver.postReturnDown(events)
            returnDownCount += 1
            returnUpAttemptCount += 1
            try driver.postReturnUp(events)
            returnUpCount += 1

            let verification = try driver.verification(
                panel: initialPanel.element,
                sheet: initialSheet.sheet,
                token: token,
                previousWriteSequence: finalPanel.status.writeSequence
            )
            guard verification.frontmostMatches,
                  verification.goSheetConfirmedAbsent,
                  verification.panel == initialPanel.element,
                  let status = verification.status else {
                return outcome(.unverified, "verification evidence incomplete", goToCount, returnDownCount, returnUpCount, goToAttemptCount, returnDownAttemptCount, returnUpAttemptCount)
            }
            let verifiedToken = try OracleStatusValidator.validate(
                status: status,
                panelNonce: token.panelNonce,
                expectedPID: request.expectedProcessIdentifier,
                hostInstanceID: token.hostInstanceID,
                generation: token.generation,
                previousWriteSequence: finalPanel.status.writeSequence,
                nowUptime: driver.nowUptime(),
                maximumAge: 0.5
            )
            guard verifiedToken == token,
                  status.selectedPaths.isEmpty,
                  canonical(status.directoryPath) == canonical(request.targetPath) else {
                return outcome(.unverified, "bound status did not prove target", goToCount, returnDownCount, returnUpCount, goToAttemptCount, returnDownAttemptCount, returnUpAttemptCount)
            }
            return outcome(.succeeded, "independent target verification matched", goToCount, returnDownCount, returnUpCount, goToAttemptCount, returnDownAttemptCount, returnUpAttemptCount)
        } catch {
            let state: NavigationOutcomeState = returnAttempted ? .unverified : .aborted
            let code: NavigationOutcomeCode
            if case ExperimentAuthorizationError.insufficientCapability = error {
                code = .stageBoundary
            } else {
                code = .failure
            }
            return outcome(state, String(describing: error), goToCount, returnDownCount, returnUpCount, goToAttemptCount, returnDownAttemptCount, returnUpAttemptCount, code: code)
        }
    }

    private func requireHost() throws {
        let context = driver.hostContext()
        guard context.isTrusted,
              context.frontmostProcessIdentifier == request.expectedProcessIdentifier,
              context.bundleIdentifier == request.expectedBundleID,
              !context.isSecureInput else {
            throw NavigationError.invalidEvidence("host context mismatch")
        }
    }

    private func validPanel(
        previousWriteSequence: UInt64?,
        expectedHost: String?,
        expectedGeneration: Int?
    ) throws -> NavigationPanelEvidence<D.Element> {
        let panel = try driver.panel()
        guard panel.hasUniqueOpenPanel,
              !panel.isTruncated,
              panel.hasStableGenerationToken,
              panel.targetExists,
              panel.targetIsDirectory else {
            throw NavigationError.invalidEvidence("invalid panel or target")
        }
        _ = try OracleStatusValidator.validate(
            status: panel.status,
            panelNonce: panel.axPanelNonce,
            expectedPID: request.expectedProcessIdentifier,
            hostInstanceID: expectedHost ?? panel.status.hostInstanceID,
            generation: expectedGeneration ?? panel.status.generation,
            previousWriteSequence: previousWriteSequence,
            nowUptime: driver.nowUptime(),
            maximumAge: 0.5
        )
        return panel
    }

    private func validSheet(panel: D.Element) throws -> NavigationGoSheetEvidence<D.Element> {
        let sheet = try driver.goToSheet(panel: panel)
        guard sheet.panel == panel,
              sheet.isGoToWindow,
              sheet.hasUniquePathField,
              sheet.hasUniqueGoToWindow else {
            throw NavigationError.invalidEvidence("invalid or ambiguous go-to sheet")
        }
        return sheet
    }

    private func canonical(_ path: String?) -> String? {
        path.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path }
    }

    private func outcome(
        _ state: NavigationOutcomeState,
        _ reason: String,
        _ goTo: Int,
        _ down: Int,
        _ up: Int,
        _ goToAttempts: Int,
        _ downAttempts: Int,
        _ upAttempts: Int,
        code: NavigationOutcomeCode = .unspecified
    ) -> NavigationOutcome {
        NavigationOutcome(
            state: state,
            reason: reason,
            goToPostCount: goTo,
            returnDownPostCount: down,
            returnUpPostCount: up,
            goToAttemptCount: goToAttempts,
            returnDownAttemptCount: downAttempts,
            returnUpAttemptCount: upAttempts,
            code: code
        )
    }
}
