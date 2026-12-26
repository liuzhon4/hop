import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import PanelHelperCore
import PanelProbeCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settingsStore = SettingsStore()
    private var settings = HelperSettings()
    private var folderResolution = FolderResolution(folderURL: nil, source: .finder, fallback: true, description: "未找到 Finder 窗口")
    private var finderTargets: [URL] = []
    private var userSelectedTargetPath: String?
    private var folderURL: URL? {
        resolvedSelectedTargetPath().map { URL(fileURLWithPath: $0) }
    }
    private var folderResolver: FolderSourceResolver!
    private let logger = DiagnosticLogger()
    private let stateWriter = StateSnapshotWriter()
    private var detector: PanelDetector!
    private var coordinator: NavigationCoordinator!
    private var floating: FloatingPanelController!
    private var statusController: StatusItemController!
    private var timer: Timer?
    private var lastSettingsModification: Date?
    private var lastAction: String?
    private var lastObservedToken: GenerationToken?
    private var dismissedTargetsSignatureByToken: [GenerationToken: String] = [:]
    private var resolvedTokens: Set<GenerationToken> = []
    private var failureMessageByToken: [GenerationToken: String] = [:]
    private var lastPromptVisible = false
    private var lastPromptTarget: String?
    private var lastTargetScan: TimeInterval = 0
    private var settingsWindowController: SettingsWindowController!
    private var settingsViewModel: SettingsViewModel!
    private var updateController: UpdateController!
    private var lastExternalFrontmostBundleIdentifier: String?
    private var launchGuideTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings = settingsStore.load()
        folderResolver = FolderSourceResolver(settingsStore: settingsStore)
        lastSettingsModification = settingsModificationDate()

        detector = PanelDetector()
        coordinator = NavigationCoordinator(
            logger: logger,
            detailedPaths: { [weak self] in self?.settings.logDetailedPaths ?? false }
        )
        floating = FloatingPanelController(
            onConfirm: { [weak self] in self?.confirmJump() },
            onDecline: { [weak self] in self?.declineJump() },
            onSelectTarget: { [weak self] path in self?.selectTarget(path) }
        )
        statusController = StatusItemController()
        let appVersionString = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        let currentVersion = SemanticVersion(appVersionString) ?? SemanticVersion(major: 0)
        let updatePublicKey = Bundle.main.object(forInfoDictionaryKey: "HopUpdatePublicKey") as? String
        updateController = UpdateController(
            fetch: {
                try await GitHubReleaseClient(userAgent: "Hop/\(appVersionString)").fetchLatestRelease()
            },
            downloader: URLSessionUpdateDownloader(),
            installer: UpdateInstaller(),
            settingsStore: settingsStore,
            currentVersion: currentVersion,
            publicKeyBase64: updatePublicKey
        )
        settingsViewModel = SettingsViewModel(
            currentVersion: appVersionString,
            statusProvider: { [weak self] in
                self?.currentAccessibilityStatus() ?? AccessibilityStatus(inputs: AccessibilityStatusInputs(
                    perTargetSupported: false,
                    globalOverride: false,
                    anyAccess: false,
                    finderTrusted: false,
                    lastExternalBundleIdentifier: nil,
                    lastExternalTrusted: true,
                    canPostEvents: false
                ))
            },
            signingKindProvider: { AppSignature.current() },
            publicKeyConfigured: !(updatePublicKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            updateStateProvider: { [weak self] in self?.updateController?.state ?? UpdateState() },
            openSystemSettings: { [weak self] in self?.requestAccessibility() },
            checkUpdates: { [weak self] in self?.updateController?.checkNow(manual: true) },
            setAutoCheck: { [weak self] enabled in self?.updateController?.setAutoCheckEnabled(enabled) },
            skipUpdate: { [weak self] release in self?.updateController?.skip(release) },
            unskipUpdate: { [weak self] in self?.updateController?.unskip() },
            downloadAndInstall: { [weak self] release in self?.updateController?.downloadAndInstall(release) },
            cancelDownload: { [weak self] in self?.updateController?.cancelDownload() },
            clearLastUpdatedBanner: { [weak self] in self?.updateController?.clearLastUpdatedBanner() },
            revealInFinder: { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
            openURL: { NSWorkspace.shared.open($0) }
        )
        settingsWindowController = SettingsWindowController(viewModel: settingsViewModel)
        statusController.onOpenPermissions = { [weak self] in self?.openSettings(tab: .permissions) }
        statusController.onOpenSettings = { [weak self] in self?.openSettings(tab: nil) }
        statusController.onCheckUpdates = { [weak self] in self?.handleCheckUpdatesMenu() }
        statusController.onQuit = { NSApp.terminate(nil) }
        updateController.onOpenSettings = { [weak self] in self?.openSettings(tab: .updates) }
        updateController.onStateChange = { [weak self] state in
            self?.settingsViewModel.applyUpdateState(state)
        }
        updateController.onMenuTitleChange = { [weak self] title in
            self?.statusController.updateUpdateTitle(title)
        }

        detector.onChange = { [weak self] observation in self?.observationChanged(observation) }
        coordinator.onStateChange = { [weak self] in self?.refreshUI() }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        refreshFinderTargets()
        lastTargetScan = ProcessInfo.processInfo.systemUptime
        _ = detector.poll()
        recordExternalFrontmost(detector.lastFrontmost)
        logger.log(
            "launch",
            detail: "folder=\(LogRedactor.path(folderURL?.path ?? "", detailed: settings.logDetailedPaths)) source=finder fallback=\(folderResolution.fallback) axTrusted=\(isAccessibilityTrusted())"
        )
        refreshUI()
        statusController.updateUpdateTitle(updateController.menuTitle())
        updateController.start()

        let timer = Timer(timeInterval: 0.25, target: self, selector: #selector(pollTimerFired), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        scheduleLaunchGuideIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        updateController?.stop()
        NotificationCenter.default.removeObserver(self)
        logger.log("terminate")
    }

    @objc private func pollTimerFired() {
        if let modified = settingsModificationDate(), modified != lastSettingsModification {
            lastSettingsModification = modified
            settings = settingsStore.load()
            refreshUI()
        }
        let now = ProcessInfo.processInfo.systemUptime
        let scanInterval: TimeInterval = detector.current == nil ? 1.0 : 0.25
        if now - lastTargetScan >= scanInterval {
            lastTargetScan = now
            refreshFinderTargets()
        }
        let previousFrontmost = detector.lastFrontmost?.bundleIdentifier
        _ = detector.poll()
        recordExternalFrontmost(detector.lastFrontmost)
        if detector.lastFrontmost?.bundleIdentifier != previousFrontmost {
            refreshUI()
        }
    }

    private func refreshFinderTargets() {
        let targets = folderResolver.resolveFinderTargets()
        guard targets != finderTargets else { return }
        finderTargets = targets
        if let userSelectedTargetPath,
           !targets.contains(where: { canonicalPath($0.path) == canonicalPath(userSelectedTargetPath) }) {
            self.userSelectedTargetPath = nil
        }
        let primary = targets.first
        folderResolution = FolderResolution(
            folderURL: primary,
            source: .finder,
            fallback: primary == nil,
            description: primary == nil ? "未找到 Finder 窗口" : "Finder 最后访问"
        )
        logger.log(
            "finder_path_changed",
            detail: "folder=\(LogRedactor.path(folderURL?.path ?? "", detailed: settings.logDetailedPaths)) count=\(targets.count) fallback=\(folderResolution.fallback)"
        )
        refreshUI()
    }

    private func scheduleLaunchGuideIfNeeded() {
        let timer = Timer(timeInterval: 0.35, target: self, selector: #selector(launchGuideTimerFired), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        launchGuideTimer = timer
    }

    @objc private func launchGuideTimerFired() {
        launchGuideTimer = nil
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        let firstRun = !settings.onboardingShown
        let versionChanged = settings.lastLaunchedVersion != current
        do {
            settings = try settingsStore.setLastLaunchedVersion(current)
            lastSettingsModification = settingsModificationDate()
        } catch {
            settings.lastLaunchedVersion = current
        }
        let persistedUpdated = settings.lastUpdatedToVersion
        let updatedMatches = persistedUpdated == current
        if persistedUpdated != nil {
            updateController.seedLastUpdatedVersion(updatedMatches ? current : nil)
            do {
                settings = try settingsStore.setLastUpdatedToVersion(nil)
                lastSettingsModification = settingsModificationDate()
            } catch {
                settings.lastUpdatedToVersion = nil
            }
        }
        settingsViewModel.applyUpdateState(updateController.state)
        let authorized = currentAccessibilityStatus().isAuthorized
        let presentation = LaunchPresentationPolicy.decide(
            firstRun: firstRun,
            versionChanged: versionChanged,
            authorized: authorized,
            updatedVersionMatches: updatedMatches,
            currentVersion: current
        )
        switch presentation {
        case .none:
            break
        case .permissionsGuide:
            if !settings.onboardingShown {
                do {
                    settings = try settingsStore.setOnboardingShown(true)
                    lastSettingsModification = settingsModificationDate()
                } catch {
                    settings.onboardingShown = true
                }
            }
            logger.log("onboarding_prompted", detail: "mode=settings_window")
            refreshUI()
            openSettings(tab: .permissions)
        case .updateSuccess:
            openSettings(tab: .updates)
        }
    }

    @objc private func screenParametersChanged() {
        refreshUI()
    }

    private func settingsModificationDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: settingsStore.settingsURL.path))?[.modificationDate] as? Date
    }

    private func observationChanged(_ observation: PanelObservation?) {
        if let observation {
            if observation.token != lastObservedToken {
                lastObservedToken = observation.token
                dismissedTargetsSignatureByToken.removeAll()
                resolvedTokens.removeAll()
                failureMessageByToken.removeAll()
                userSelectedTargetPath = nil
                lastAction = nil
                lastPromptVisible = false
                lastPromptTarget = nil
                if coordinator.lastOutcome != nil || coordinator.lastOutcomeMessage != nil {
                    coordinator.clearMessage()
                }
            }
            logger.log(
                "panel_detected",
                detail: "bundle=\(observation.bundleIdentifier) pid=\(observation.processIdentifier) window=\(observation.windowNumber) dir=\(LogRedactor.path(observation.directory.directoryPath ?? "unknown", detailed: settings.logDetailedPaths))"
            )
            lastTargetScan = ProcessInfo.processInfo.systemUptime
            refreshFinderTargets()
        } else {
            logger.log("panel_hidden")
        }
        refreshUI()
    }

    private func confirmJump() {
        guard !coordinator.isNavigating else { return }
        guard let observation = detector.current, let folderURL else { return }
        let token = observation.token
        if resolvedTokens.contains(token) || coordinator.isTokenConsumed(token) { return }
        lastAction = "confirm"
        failureMessageByToken[token] = nil
        logger.log(
            "prompt_confirmed",
            detail: "bundle=\(observation.bundleIdentifier) pid=\(observation.processIdentifier) window=\(observation.windowNumber) folder=\(LogRedactor.path(folderURL.path, detailed: settings.logDetailedPaths))"
        )
        let result = coordinator.handleLocateClick(observation: observation, folderURL: folderURL)
        switch result {
        case .completed(let outcome):
            switch outcome.state {
            case .succeeded, .alreadyAtTarget:
                resolvedTokens.insert(token)
                logger.log("prompt_jump_result", detail: "state=\(outcome.state.rawValue)")
            case .aborted, .unverified:
                failureMessageByToken[token] = coordinator.lastOutcomeMessage ?? "跳转未完成"
                logger.log("prompt_jump_result", detail: "state=\(outcome.state.rawValue) reason=\(outcome.reason)")
            }
        case .blockedTokenConsumed:
            resolvedTokens.insert(token)
            logger.log("prompt_blocked", detail: "reason=token_consumed")
        case .blockedAlreadyAtTarget:
            failureMessageByToken[token] = "已在该目录"
            logger.log("prompt_blocked", detail: "reason=already_at_target")
        case .blockedEmptyFolder:
            failureMessageByToken[token] = "目录为空，暂不支持跳转"
            logger.log("prompt_blocked", detail: "reason=folder_empty")
        case .blockedPermission:
            logger.log("prompt_blocked", detail: "reason=permission")
        case .blockedNoFolder, .blockedNoPanel, .ignoredAlreadyNavigating:
            break
        }
        refreshUI()
    }

    private func declineJump() {
        guard let observation = detector.current, let folderURL else { return }
        let targets = makeConfirmTargets()
        guard !targets.isEmpty else { return }
        dismissedTargetsSignatureByToken[observation.token] = ConfirmPromptBuilder.candidatesSignature(for: targets.map(\.path))
        failureMessageByToken[observation.token] = nil
        lastAction = "decline"
        logger.log(
            "prompt_declined",
            detail: "bundle=\(observation.bundleIdentifier) pid=\(observation.processIdentifier) window=\(observation.windowNumber) folder=\(LogRedactor.path(folderURL.path, detailed: settings.logDetailedPaths)) count=\(targets.count)"
        )
        refreshUI()
    }

    private func selectTarget(_ path: String) {
        guard let match = finderTargets.first(where: { canonicalPath($0.path) == canonicalPath(path) }) else { return }
        let canonical = canonicalPath(match.path) ?? match.path
        guard canonical != canonicalPath(userSelectedTargetPath) else { return }
        userSelectedTargetPath = canonical
        logger.log(
            "prompt_target_selected",
            detail: "folder=\(LogRedactor.path(canonical, detailed: settings.logDetailedPaths))"
        )
        refreshUI()
    }

    private func requestAccessibility() {
        let targets = accessibilityRequestTargets()
        let trusted = SystemSettingsLaunch.openAccessibilityPane(
            requestAccess: { AccessibilityPermission.requestAccess(for: targets) },
            openURL: { NSWorkspace.shared.open($0) }
        )
        logger.log("accessibility_request", detail: "trusted=\(trusted) targets=\(targets.count)")
        refreshUI()
    }

    private func requiredAccessibilityTargets() -> [String] {
        AccessibilityPermission.requiredTargets(
            frontmostBundleIdentifier: detector?.lastFrontmost?.bundleIdentifier,
            excluding: Bundle.main.bundleIdentifier
        )
    }

    private func isAccessibilityTrusted() -> Bool {
        AccessibilityPermission.isTrusted(for: requiredAccessibilityTargets())
    }

    private func accessibilityRequestTargets() -> [String] {
        let selfBundle = Bundle.main.bundleIdentifier
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleIdentifier)
            .filter { AccessibilityStatusEvaluator.isTrackableExternalBundle($0, selfBundleIdentifier: selfBundle) }
        return AccessibilityPermission.requestTargets(
            frontmostBundleIdentifier: lastExternalFrontmostBundleIdentifier,
            runningRegularBundleIdentifiers: running,
            excluding: selfBundle
        )
    }

    private func currentAccessibilityStatus() -> AccessibilityStatus {
        let perTargetSupported = ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        )
        let anyAccess = AXIsProcessTrusted()
        let lastExternal = lastExternalFrontmostBundleIdentifier
        let globalOverride: Bool
        let finderTrusted: Bool
        let lastExternalTrusted: Bool
        if perTargetSupported {
            globalOverride = AccessibilityPermission.isTrustedForAllApplications()
            finderTrusted = AccessibilityPermission.isTrusted(for: [AccessibilityPermission.finderBundleIdentifier])
            lastExternalTrusted = lastExternal.map { AccessibilityPermission.isTrusted(for: [$0]) } ?? true
        } else {
            globalOverride = false
            finderTrusted = anyAccess
            lastExternalTrusted = anyAccess
        }
        return AccessibilityStatus(inputs: AccessibilityStatusInputs(
            perTargetSupported: perTargetSupported,
            globalOverride: globalOverride,
            anyAccess: anyAccess,
            finderTrusted: finderTrusted,
            lastExternalBundleIdentifier: lastExternal,
            lastExternalTrusted: lastExternalTrusted,
            canPostEvents: CGPreflightPostEventAccess()
        ))
    }

    private func recordExternalFrontmost(_ front: FrontmostApplication?) {
        guard let bundle = front?.bundleIdentifier,
              AccessibilityStatusEvaluator.isTrackableExternalBundle(
                  bundle,
                  selfBundleIdentifier: Bundle.main.bundleIdentifier
              ) else {
            return
        }
        lastExternalFrontmostBundleIdentifier = bundle
    }

    private func openSettings(tab: SettingsViewModel.Tab?) {
        settingsWindowController.show(tab: tab)
    }

    private func handleCheckUpdatesMenu() {
        openSettings(tab: .updates)
        if !updateController.hasKnownAvailableUpdate() && updateController.state.canStartCheck {
            updateController.checkNow(manual: true)
        }
    }

    private func makePromptContent(trusted: Bool) -> ConfirmPromptContent {
        let observation = detector.current
        let targets = makeConfirmTargets()
        let token = observation?.token
        let consumed = token.map { coordinator.isTokenConsumed($0) } ?? false
        let resolvedByOutcome = coordinator.lastOutcome?.state == .succeeded
        let resolved = resolvedByOutcome || (token.map { resolvedTokens.contains($0) } ?? false)
        let dismissed = token.flatMap { dismissedTargetsSignatureByToken[$0] }
        let failure = token.flatMap { failureMessageByToken[$0] }
        let selectedPath = targets.first {
            canonicalPath($0.path) == canonicalPath(userSelectedTargetPath)
        }?.path ?? targets.first?.path
        return ConfirmPromptBuilder.make(
            observation: observation,
            targets: targets,
            selectedPath: selectedPath,
            axTrusted: trusted,
            isNavigating: coordinator.isNavigating,
            consumedToken: consumed,
            resolvedToken: resolved,
            dismissedTargetsSignature: dismissed,
            lastFailureMessage: failure
        )
    }

    private func makeConfirmTargets() -> [ConfirmTarget] {
        let panelDirectory = canonicalPath(detector.current?.directory.directoryPath)
        return finderTargets.compactMap { url in
            let canonicalURL = URL(fileURLWithPath: url.path).standardizedFileURL.resolvingSymlinksInPath()
            let path = canonicalURL.path
            let folderName = canonicalURL.lastPathComponent
            switch FolderInspector.inspect(canonicalURL) {
            case .missing:
                return nil
            case .empty:
                return ConfirmTarget(path: path, folderName: folderName, state: .empty)
            case .ok:
                return ConfirmTarget(path: path, folderName: folderName, state: panelDirectory == path ? .alreadyAtTarget : .ready)
            }
        }
    }

    private func resolvedSelectedTargetPath() -> String? {
        if let userSelectedTargetPath,
           let match = finderTargets.first(where: { canonicalPath($0.path) == canonicalPath(userSelectedTargetPath) }) {
            return canonicalPath(match.path) ?? match.path
        }
        guard let first = finderTargets.first else { return nil }
        return canonicalPath(first.path) ?? first.path
    }

    private func refreshUI() {
        let trusted = isAccessibilityTrusted()
        let prompt = makePromptContent(trusted: trusted)
        floating.update(prompt)
        statusController.update(permissionMode: currentAccessibilityStatus().mode)

        let observation = detector.current
        if prompt.visible {
            if !lastPromptVisible {
                logger.log(
                    "prompt_shown",
                    detail: "bundle=\(observation?.bundleIdentifier ?? "") pid=\(observation?.processIdentifier ?? -1) window=\(observation?.windowNumber ?? -1) folder=\(LogRedactor.path(prompt.targetPath, detailed: settings.logDetailedPaths)) count=\(prompt.targets.count) canConfirm=\(prompt.canConfirm)"
                )
            } else if canonicalPath(lastPromptTarget) != canonicalPath(prompt.targetPath) {
                logger.log(
                    "prompt_target_changed",
                    detail: "bundle=\(observation?.bundleIdentifier ?? "") pid=\(observation?.processIdentifier ?? -1) window=\(observation?.windowNumber ?? -1) folder=\(LogRedactor.path(prompt.targetPath, detailed: settings.logDetailedPaths))"
                )
            }
        } else if lastPromptVisible {
            logger.log("prompt_hidden")
        }
        lastPromptVisible = prompt.visible
        lastPromptTarget = prompt.visible ? prompt.targetPath : nil
        writeState(prompt: prompt, trusted: trusted)
    }

    private func canonicalPath(_ path: String?) -> String? {
        path.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path }
    }

    private func writeState(prompt: ConfirmPromptContent, trusted: Bool) {
        let front = LiveFrontmostProvider().frontmost()
        func rectArray(_ rect: CGRect?) -> [Double]? {
            guard let rect else { return nil }
            return [Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height)]
        }
        let snapshot = HelperStateSnapshot(
            helperPID: ProcessInfo.processInfo.processIdentifier,
            axTrusted: trusted,
            screenCapturePreflight: CGPreflightScreenCaptureAccess(),
            frontmostPID: front?.processIdentifier ?? -1,
            frontmostBundle: front?.bundleIdentifier,
            helperIsFrontmost: front?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
            folderPath: folderURL?.path,
            floatingVisible: prompt.visible && floating.panel.isVisible,
            floatingFrameTopLeft: rectArray(floating.lastFloatingFrameTopLeft),
            locateButtonFrameTopLeft: rectArray(floating.lastYesButtonFrameTopLeft),
            copyButtonFrameTopLeft: rectArray(floating.lastNoButtonFrameTopLeft),
            statusText: prompt.statusText,
            canLocate: prompt.canConfirm,
            isNavigating: coordinator.isNavigating,
            detectedPanel: detector.current.map { DetectedPanelSnapshot(observation: $0) },
            lastOutcomeState: coordinator.lastOutcome?.state.rawValue,
            lastOutcomeReason: coordinator.lastOutcome?.reason,
            lastAction: lastAction,
            autoLocateBundleIDs: [],
            disabledBundleIDs: [],
            stats: HelperStats(),
            folderSourceKind: FolderSourceKind.finder.rawValue,
            folderSourceDescription: folderResolution.description,
            folderFallback: folderResolution.fallback,
            loginItemEnabled: false,
            onboardingShown: settings.onboardingShown,
            promptVisible: prompt.visible,
            promptQuestion: prompt.displayTitle,
            promptTargetPath: prompt.visible ? prompt.targetPath : nil,
            promptTargetFolderName: prompt.visible ? prompt.targetFolderName : nil,
            promptStatusText: prompt.statusText,
            promptCanConfirm: prompt.canConfirm,
            promptCanDismiss: prompt.canDismiss,
            yesButtonFrameTopLeft: rectArray(floating.lastYesButtonFrameTopLeft),
            noButtonFrameTopLeft: rectArray(floating.lastNoButtonFrameTopLeft),
            promptTargetPaths: prompt.visible ? prompt.targets.map(\.path) : nil
        )
        stateWriter.write(snapshot)
    }
}
