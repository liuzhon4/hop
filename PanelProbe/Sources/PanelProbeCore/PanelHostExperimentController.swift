import ApplicationServices
import Foundation

public struct ExperimentResult: Codable {
    public let stage: ExperimentStage
    public let outcome: NavigationOutcome
    public let auditEvents: [NavigationAuditEvent]
    public let frontmostBefore: Int32?
    public let frontmostAfter: Int32?
    public let experimentID: String
    public let manifestDigest: String
    public let authorizedToken: GenerationToken?
    public let actualToken: GenerationToken?
    public let canonicalTarget: String
    public let statusEvidence: [PanelHostStatus]
    public let panelIdentityMatches: Bool?
    public let goToWindowCount: Int?
    public let pathFieldCount: Int?
    public let finalDirectory: String?
    public let selectedPaths: [String]

    public init(
        stage: ExperimentStage,
        outcome: NavigationOutcome,
        auditEvents: [NavigationAuditEvent],
        frontmostBefore: Int32?,
        frontmostAfter: Int32?,
        experimentID: String = "",
        manifestDigest: String = "",
        authorizedToken: GenerationToken? = nil,
        actualToken: GenerationToken? = nil,
        canonicalTarget: String = "",
        statusEvidence: [PanelHostStatus] = [],
        panelIdentityMatches: Bool? = nil,
        goToWindowCount: Int? = nil,
        pathFieldCount: Int? = nil,
        finalDirectory: String? = nil,
        selectedPaths: [String] = []
    ) {
        self.stage = stage
        self.outcome = outcome
        self.auditEvents = auditEvents
        self.frontmostBefore = frontmostBefore
        self.frontmostAfter = frontmostAfter
        self.experimentID = experimentID
        self.manifestDigest = manifestDigest
        self.authorizedToken = authorizedToken
        self.actualToken = actualToken
        self.canonicalTarget = canonicalTarget
        self.statusEvidence = statusEvidence
        self.panelIdentityMatches = panelIdentityMatches
        self.goToWindowCount = goToWindowCount
        self.pathFieldCount = pathFieldCount
        self.finalDirectory = finalDirectory
        self.selectedPaths = selectedPaths
    }
}

public final class PanelHostExperimentController {
    private let reader: AXReading
    private let statusURL: URL
    private let targetPath: String
    private let makeAudit: () -> NavigationAuditLog
    private let setter: AXMutationClient.Setter?
    private let poster: CGEventPosting
    private let authorizer: ExperimentAuthorizing
    private let safetyStore: URL
    private let hostContextProvider: (() -> NavigationHostContext)?
    private let statusProvider: (() throws -> PanelHostStatus)?

    public init(
        reader: AXReading,
        statusURL: URL,
        targetPath: String,
        makeAudit: @escaping () -> NavigationAuditLog = { NavigationAuditLog() },
        setter: AXMutationClient.Setter? = nil,
        poster: CGEventPosting = SystemCGEventPoster(),
        authorizer: ExperimentAuthorizing = DenyAllExperimentAuthorization(),
        safetyStore: URL = SafetyStore.defaultDirectory,
        hostContextProvider: (() -> NavigationHostContext)? = nil,
        statusProvider: (() throws -> PanelHostStatus)? = nil
    ) {
        self.reader = reader
        self.statusURL = statusURL
        self.targetPath = targetPath
        self.makeAudit = makeAudit
        self.setter = setter
        self.poster = poster
        self.authorizer = authorizer
        self.safetyStore = safetyStore
        self.hostContextProvider = hostContextProvider
        self.statusProvider = statusProvider
    }

    public func run(
        manifest: ExperimentManifest,
        context: ExperimentAuthorizationContext,
        nowUptime: Double
    ) throws -> ExperimentResult {
        try NavigationTargetConsistency.validate(
            driverTarget: targetPath,
            requestTarget: context.targetPath
        )
        let authorization = try authorizer.authorize(
            manifest: manifest,
            stage: manifest.stage,
            context: context,
            nowUptime: nowUptime
        )
        let audit = makeAudit()
        let authorizedTarget = authorization.targetPath
        let driver = SystemNavigationDriver(
            processIdentifier: context.processIdentifier,
            reader: reader,
            statusURL: statusURL,
            targetPath: authorizedTarget,
            fixtureHost: true,
            mutationClient: AXMutationClient(audit: audit, context: context, setter: setter ?? { element, attribute, value in
                let status = AXUIElementSetAttributeValue(element.element, attribute as CFString, value as CFTypeRef)
                guard status == .success else { throw ExperimentAuthorizationError.authorizationDenied }
            }),
            eventBackend: CGEventBackend(
                audit: audit, poster: poster, context: context, safetyStore: safetyStore
            ),
            authorization: authorization,
            hostContextProvider: hostContextProvider,
            statusProvider: statusProvider
        )
        let initialPanel = try driver.panel()
        let actualToken = GenerationToken(
            hostInstanceID: initialPanel.status.hostInstanceID,
            processIdentifier: context.processIdentifier,
            generation: initialPanel.status.generation,
            panelNonce: initialPanel.axPanelNonce
        )
        let before = driver.hostContext().frontmostProcessIdentifier
        if manifest.stage == .inspect {
            let outcome = NavigationOutcome(
                state: .succeeded,
                reason: "read-only inspection completed",
                goToPostCount: 0,
                returnDownPostCount: 0,
                returnUpPostCount: 0
            )
            return makeResult(
                manifest: manifest,
                authorization: authorization,
                actualToken: actualToken,
                initialPanel: initialPanel,
                outcome: outcome,
                auditEvents: audit.events,
                before: before,
                driver: driver
            )
        }
        let request = NavigationRequest(
            expectedProcessIdentifier: context.processIdentifier,
            expectedBundleID: context.bundleIdentifier,
            targetPath: authorizedTarget,
            workingDirectory: safetyStore
        )
        let raw = NavigationSession(
            driver: driver,
            request: request,
            safetyStoreDirectory: safetyStore,
            authorizedToken: authorization.token
        ).run()
        let evaluated = evaluate(
            stage: manifest.stage,
            outcome: raw,
            experimentID: manifest.experimentID,
            auditEvents: audit.events
        )
        return makeResult(
            manifest: manifest,
            authorization: authorization,
            actualToken: actualToken,
            initialPanel: initialPanel,
            outcome: evaluated,
            auditEvents: audit.events,
            before: before,
            driver: driver
        )
    }

    private func makeResult(
        manifest: ExperimentManifest,
        authorization: ExperimentAuthorization,
        actualToken: GenerationToken,
        initialPanel: NavigationPanelEvidence<AXElementIdentity>,
        outcome: NavigationOutcome,
        auditEvents: [NavigationAuditEvent],
        before: Int32?,
        driver: SystemNavigationDriver
    ) -> ExperimentResult {
        let finalPanel = try? driver.panel()
        let statusEvidence = [initialPanel.status] + (finalPanel.map { [$0.status] } ?? [])
        let sheets = finalPanel.flatMap { try? reader.goToSheets(panel: $0.element) } ?? []
        let fieldCount = sheets.count == 1
            ? try? reader.pathFields(sheet: sheets[0]).count
            : nil
        return ExperimentResult(
            stage: manifest.stage,
            outcome: outcome,
            auditEvents: auditEvents,
            frontmostBefore: before,
            frontmostAfter: driver.hostContext().frontmostProcessIdentifier,
            experimentID: manifest.experimentID,
            manifestDigest: ManifestExperimentAuthorizing.digest(manifest),
            authorizedToken: authorization.token,
            actualToken: actualToken,
            canonicalTarget: authorization.targetPath,
            statusEvidence: statusEvidence,
            panelIdentityMatches: finalPanel?.element == initialPanel.element,
            goToWindowCount: sheets.count,
            pathFieldCount: fieldCount,
            finalDirectory: finalPanel?.status.directoryPath,
            selectedPaths: finalPanel?.status.selectedPaths ?? []
        )
    }

    private func evaluate(
        stage: ExperimentStage,
        outcome: NavigationOutcome,
        experimentID: String,
        auditEvents: [NavigationAuditEvent]
    ) -> NavigationOutcome {
        if stage == .confirm { return outcome }
        let events = auditEvents.filter { $0.experimentID == experimentID }
        let stageBoundary = outcome.code == .stageBoundary
        let noReturn = outcome.returnDownAttemptCount == 0 && outcome.returnUpAttemptCount == 0
        switch stage {
        case .goTo:
            let noPreparation = !events.contains {
                $0.mutation == .pathWrite || $0.mutation == .focus
            }
            if stageBoundary, noReturn, noPreparation, outcome.goToPostCount == 1 {
                return succeeded(outcome, reason: "goTo stage completed without preparation")
            }
        case .prepare:
            let wrotePath = events.contains { $0.phase == .confirmed && $0.mutation == .pathWrite }
            let focused = events.contains { $0.phase == .confirmed && $0.mutation == .focus }
            if stageBoundary, noReturn, wrotePath, focused, outcome.goToPostCount == 1 {
                return succeeded(outcome, reason: "prepare stage completed without Return")
            }
        case .inspect, .confirm:
            break
        }
        return NavigationOutcome(
            state: .unverified,
            reason: "stage boundary or evidence mismatch: \(outcome.reason)",
            goToPostCount: outcome.goToPostCount,
            returnDownPostCount: outcome.returnDownPostCount,
            returnUpPostCount: outcome.returnUpPostCount,
            goToAttemptCount: outcome.goToAttemptCount,
            returnDownAttemptCount: outcome.returnDownAttemptCount,
            returnUpAttemptCount: outcome.returnUpAttemptCount,
            code: .failure
        )
    }

    private func succeeded(_ outcome: NavigationOutcome, reason: String) -> NavigationOutcome {
        NavigationOutcome(
            state: .succeeded,
            reason: reason,
            goToPostCount: outcome.goToPostCount,
            returnDownPostCount: outcome.returnDownPostCount,
            returnUpPostCount: outcome.returnUpPostCount,
            goToAttemptCount: outcome.goToAttemptCount,
            returnDownAttemptCount: outcome.returnDownAttemptCount,
            returnUpAttemptCount: outcome.returnUpAttemptCount
        )
    }
}
