import ApplicationServices
import Foundation
import PanelProbeCore

public protocol NavigationExecuting {
    func navigate(observation: PanelObservation, targetFolder: URL) -> NavigationOutcome
}

public struct LiveExternalNavigationExecutor: NavigationExecuting {
    public init() {}

    public func navigate(observation: PanelObservation, targetFolder: URL) -> NavigationOutcome {
        let reader = ExternalAXReadClient(processIdentifier: observation.processIdentifier)
        let controller = ExternalExperimentController(
            reader: reader,
            targetPath: targetFolder.path,
            authorizer: LiveExternalNavigationAuthorizing()
        )
        let now = ProcessInfo.processInfo.systemUptime
        let manifest = ExperimentManifest(
            experimentID: "live-\(UUID().uuidString)",
            stage: .confirm,
            expectedBundleID: observation.bundleIdentifier,
            expectedProcessIdentifier: observation.processIdentifier,
            token: observation.token,
            targetPath: targetFolder.path,
            createdAtUptime: now,
            expiresAtUptime: now + 300,
            approvalRecord: "",
            statusFilePath: ""
        )
        let context = ExperimentAuthorizationContext(
            bundleIdentifier: observation.bundleIdentifier,
            processIdentifier: observation.processIdentifier,
            token: observation.token,
            targetPath: targetFolder.path
        )
        do {
            let result = try controller.run(manifest: manifest, context: context, nowUptime: now)
            return result.outcome
        } catch {
            return NavigationOutcome(
                state: .aborted,
                reason: String(describing: error),
                goToPostCount: 0,
                returnDownPostCount: 0,
                returnUpPostCount: 0,
                code: .failure
            )
        }
    }
}

public enum NavigationClickResult: Equatable {
    public static func == (lhs: NavigationClickResult, rhs: NavigationClickResult) -> Bool {
        switch (lhs, rhs) {
        case (.ignoredAlreadyNavigating, .ignoredAlreadyNavigating),
             (.blockedNoPanel, .blockedNoPanel),
             (.blockedPermission, .blockedPermission),
             (.blockedNoFolder, .blockedNoFolder),
             (.blockedEmptyFolder, .blockedEmptyFolder),
             (.blockedAlreadyAtTarget, .blockedAlreadyAtTarget),
             (.blockedTokenConsumed, .blockedTokenConsumed):
            return true
        case (.completed(let a), .completed(let b)):
            return a.state == b.state
                && a.reason == b.reason
                && a.code == b.code
                && a.goToPostCount == b.goToPostCount
                && a.returnDownPostCount == b.returnDownPostCount
                && a.returnUpPostCount == b.returnUpPostCount
                && a.goToAttemptCount == b.goToAttemptCount
                && a.returnDownAttemptCount == b.returnDownAttemptCount
                && a.returnUpAttemptCount == b.returnUpAttemptCount
        default:
            return false
        }
    }

    case ignoredAlreadyNavigating
    case blockedNoPanel
    case blockedPermission
    case blockedNoFolder
    case blockedEmptyFolder
    case blockedAlreadyAtTarget
    case blockedTokenConsumed
    case completed(NavigationOutcome)

    public var message: String {
        switch self {
        case .ignoredAlreadyNavigating, .blockedNoPanel:
            return ""
        case .blockedPermission:
            return "需要辅助功能权限"
        case .blockedNoFolder:
            return "请先选择当前目录"
        case .blockedEmptyFolder:
            return "目录为空，暂不支持自动定位"
        case .blockedAlreadyAtTarget:
            return "已在该目录"
        case .blockedTokenConsumed:
            return "该面板已执行过定位"
        case .completed(let outcome):
            return NavigationCoordinator.message(for: outcome)
        }
    }
}

public final class NavigationCoordinator {
    private let executor: NavigationExecuting
    private let axTrusted: (String?) -> Bool
    private let folderChecker: (URL) -> FolderCheckResult
    private let logger: DiagnosticLogger?
    private let detailedPaths: () -> Bool
    private let tokenConsumed: (GenerationToken) -> Bool

    public private(set) var isNavigating = false
    public private(set) var lastOutcomeMessage: String?
    public private(set) var lastOutcome: NavigationOutcome?
    public var onStateChange: (() -> Void)?

    public init(
        executor: NavigationExecuting = LiveExternalNavigationExecutor(),
        axTrusted: @escaping (String?) -> Bool = { bundleIdentifier in
            AccessibilityPermission.isTrusted(for: bundleIdentifier.map { [$0] } ?? [])
        },
        folderChecker: @escaping (URL) -> FolderCheckResult = { FolderInspector.inspect($0) },
        logger: DiagnosticLogger? = nil,
        detailedPaths: @escaping () -> Bool = { false },
        tokenConsumed: @escaping (GenerationToken) -> Bool = { token in
            ((try? GenerationTokenLedger(directory: SafetyStore.defaultDirectory).contains(token)) ?? true)
        }
    ) {
        self.executor = executor
        self.axTrusted = axTrusted
        self.folderChecker = folderChecker
        self.logger = logger
        self.detailedPaths = detailedPaths
        self.tokenConsumed = tokenConsumed
    }

    public func isTokenConsumed(_ token: GenerationToken) -> Bool {
        tokenConsumed(token)
    }

    public func clearMessage() {
        guard lastOutcomeMessage != nil || lastOutcome != nil else { return }
        lastOutcomeMessage = nil
        lastOutcome = nil
        onStateChange?()
    }

    public func handleLocateClick(observation: PanelObservation?, folderURL: URL?) -> NavigationClickResult {
        if isNavigating { return .ignoredAlreadyNavigating }
        guard let observation else {
            return .blockedNoPanel
        }
        guard axTrusted(observation.bundleIdentifier) else {
            let result = NavigationClickResult.blockedPermission
            lastOutcomeMessage = result.message
            logger?.log("locate_blocked", detail: "reason=permission")
            onStateChange?()
            return result
        }
        guard let folderURL else {
            let result = NavigationClickResult.blockedNoFolder
            lastOutcomeMessage = result.message
            logger?.log("locate_blocked", detail: "reason=no_folder")
            onStateChange?()
            return result
        }
        let canonicalFolder = URL(fileURLWithPath: folderURL.path).standardizedFileURL.resolvingSymlinksInPath()
        switch folderChecker(canonicalFolder) {
        case .missing:
            let result = NavigationClickResult.blockedNoFolder
            lastOutcomeMessage = result.message
            logger?.log("locate_blocked", detail: "reason=folder_missing")
            onStateChange?()
            return result
        case .empty:
            let result = NavigationClickResult.blockedEmptyFolder
            lastOutcomeMessage = result.message
            logger?.log("locate_blocked", detail: "reason=folder_empty")
            onStateChange?()
            return result
        case .ok:
            break
        }
        if canonical(observation.directory.directoryPath) == canonicalFolder.path {
            let result = NavigationClickResult.blockedAlreadyAtTarget
            lastOutcomeMessage = result.message
            logger?.log("locate_blocked", detail: "reason=already_at_target")
            onStateChange?()
            return result
        }
        if tokenConsumed(observation.token) {
            let result = NavigationClickResult.blockedTokenConsumed
            lastOutcomeMessage = result.message
            lastOutcome = NavigationOutcome(
                state: .aborted,
                reason: "generation token already consumed",
                goToPostCount: 0,
                returnDownPostCount: 0,
                returnUpPostCount: 0,
                code: .failure
            )
            logger?.log("locate_blocked", detail: "reason=token_consumed")
            onStateChange?()
            return result
        }

        isNavigating = true
        lastOutcomeMessage = nil
        lastOutcome = nil
        onStateChange?()
        logger?.log(
            "locate_start",
            detail: "bundle=\(observation.bundleIdentifier) pid=\(observation.processIdentifier) window=\(observation.windowNumber) folder=\(LogRedactor.path(canonicalFolder.path, detailed: detailedPaths()))"
        )
        let outcome = executor.navigate(observation: observation, targetFolder: canonicalFolder)
        isNavigating = false
        lastOutcome = outcome
        lastOutcomeMessage = Self.message(for: outcome)
        logger?.log(
            "locate_result",
            detail: "state=\(outcome.state.rawValue) reason=\(outcome.reason) goTo=\(outcome.goToPostCount) returnDown=\(outcome.returnDownPostCount) returnUp=\(outcome.returnUpPostCount)"
        )
        onStateChange?()
        return .completed(outcome)
    }

    public static func message(for outcome: NavigationOutcome) -> String {
        switch outcome.state {
        case .succeeded:
            return "已定位到此目录"
        case .alreadyAtTarget:
            return "已在该目录"
        case .aborted:
            return "定位未执行"
        case .unverified:
            return "定位结果无法验证"
        }
    }

    private func canonical(_ path: String?) -> String? {
        path.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path }
    }
}
