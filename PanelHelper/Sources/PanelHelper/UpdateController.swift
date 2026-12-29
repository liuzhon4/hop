import AppKit
import Foundation
import PanelHelperCore

@MainActor
final class UpdateController: NSObject {
    private(set) var state: UpdateState
    var onStateChange: ((UpdateState) -> Void)?
    var onMenuTitleChange: ((String) -> Void)?
    var onOpenSettings: (() -> Void)?

    private let fetch: @Sendable () async throws -> ReleaseInfo
    private let downloader: UpdateDownloading
    private let installer: UpdateInstaller
    private let settingsStore: SettingsStore
    private let currentVersion: SemanticVersion
    private let publicKeyBase64: String?
    private let now: () -> Date

    private var launchTimer: Timer?
    private var repeatingTimer: Timer?
    private var checkTask: Task<Void, Never>?
    private var downloadTask: Task<Void, Never>?
    private var activeDownloadID: UUID?
    private var activeDownloadDirectory: URL?
    private var activeCancellation: InstallCancellation?
    private var phaseBeforeCheck: UpdateState.Phase?

    init(
        fetch: @escaping @Sendable () async throws -> ReleaseInfo,
        downloader: UpdateDownloading,
        installer: UpdateInstaller,
        settingsStore: SettingsStore,
        currentVersion: SemanticVersion,
        publicKeyBase64: String?,
        now: @escaping () -> Date = Date.init
    ) {
        self.fetch = fetch
        self.downloader = downloader
        self.installer = installer
        self.settingsStore = settingsStore
        self.currentVersion = currentVersion
        self.publicKeyBase64 = publicKeyBase64
        self.now = now
        let settings = settingsStore.load()
        var state = UpdateState()
        state.autoCheckEnabled = settings.autoCheckUpdates
        state.lastCheckedAt = settings.lastUpdateCheckAt.map { Date(timeIntervalSince1970: $0) }
        state.skippedVersion = settings.skippedUpdateVersion
        self.state = state
        super.init()
    }

    func start() {
        stop()
        if state.autoCheckEnabled && state.canStartCheck && UpdateSchedule.isDue(lastCheck: state.lastCheckedAt, now: now()) {
            let timer = Timer(
                timeInterval: 5,
                target: self,
                selector: #selector(launchCheckTimerFired),
                userInfo: nil,
                repeats: false
            )
            RunLoop.main.add(timer, forMode: .common)
            launchTimer = timer
        }
        let timer = Timer(
            timeInterval: 3600,
            target: self,
            selector: #selector(hourlyTimerFired),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(timer, forMode: .common)
        repeatingTimer = timer
    }

    func stop() {
        launchTimer?.invalidate()
        launchTimer = nil
        repeatingTimer?.invalidate()
        repeatingTimer = nil
        checkTask?.cancel()
        checkTask = nil
        _ = activeCancellation?.cancel()
        activeCancellation = nil
        downloadTask?.cancel()
        downloadTask = nil
        activeDownloadID = nil
        cleanupActiveDownloadDirectory()
    }

    func setAutoCheckEnabled(_ enabled: Bool) {
        _ = try? settingsStore.setAutoCheckUpdates(enabled)
        state.autoCheckEnabled = enabled
        notify()
    }

    func checkNow(manual: Bool = true) {
        guard state.canStartCheck, checkTask == nil else { return }
        phaseBeforeCheck = state.phase
        state.phase = .checking
        notify()
        let fetch = self.fetch
        checkTask = Task { @MainActor [weak self] in
            do {
                let release = try await fetch()
                guard let self else { return }
                self.checkTask = nil
                if Task.isCancelled {
                    self.finishCheckCancelled()
                    return
                }
                self.finishSuccess(release, manual: manual)
            } catch {
                guard let self else { return }
                self.checkTask = nil
                if Task.isCancelled || Self.isCancellation(error) {
                    self.finishCheckCancelled()
                    return
                }
                self.finishFailure(error, manual: manual)
            }
        }
    }

    func skip(_ release: ReleaseInfo) {
        _ = try? settingsStore.setSkippedUpdateVersion(release.version.description)
        state.skippedVersion = release.version.description
        if case .available(let current, _) = state.phase, current.version == release.version {
            state.phase = .available(current, skipped: true)
        }
        notify()
    }

    func unskip() {
        _ = try? settingsStore.setSkippedUpdateVersion(nil)
        state.skippedVersion = nil
        if case .available(let current, _) = state.phase {
            state.phase = .available(current, skipped: false)
        }
        notify()
    }

    func downloadAndInstall(_ release: ReleaseInfo) {
        switch state.phase {
        case .downloading, .verifying, .installing:
            return
        default:
            break
        }
        guard downloadTask == nil else { return }
        if let obstacle = detectInstallObstacle() {
            state.phase = .failed(release, message: obstacle.message, downloadedFile: nil)
            notify()
            return
        }

        cleanupActiveDownloadDirectory()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HopUpdate-\(UUID().uuidString)", isDirectory: true)
        let id = UUID()
        let cancellation = InstallCancellation()
        activeDownloadID = id
        activeDownloadDirectory = directory
        activeCancellation = cancellation
        state.phase = .downloading(release, progress: 0)
        notify()

        let downloader = self.downloader
        let installer = self.installer
        let publicKey = publicKeyBase64
        downloadTask = Task { @MainActor [weak self] in
            do {
                let downloaded = try await downloader.download(
                    asset: release.asset,
                    signatureURL: release.asset.signatureURL,
                    into: directory,
                    progress: { [weak self] progress in
                        Task { @MainActor [weak self] in
                            self?.updateDownloadProgress(id: id, release: release, progress: progress)
                        }
                    }
                )
                guard let self else {
                    try? FileManager.default.removeItem(at: directory)
                    return
                }
                guard self.activeDownloadID == id, !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: directory)
                    return
                }
                self.state.phase = .verifying(release)
                self.notify()

                if let obstacle = self.detectInstallObstacle() {
                    self.downloadTask = nil
                    self.activeDownloadID = nil
                    self.activeDownloadDirectory = nil
                    self.activeCancellation = nil
                    self.state.phase = .failed(release, message: obstacle.message, downloadedFile: downloaded.zipURL)
                    self.notify()
                    return
                }

                let expectation = AppBundleExpectation(
                    bundleIdentifier: "com.liuzhon4.hop",
                    version: release.version.description,
                    architecture: self.currentArchitecture()
                )
                let plan = InstallPlan.make(
                    appURL: Bundle.main.bundleURL,
                    parentPID: ProcessInfo.processInfo.processIdentifier
                )
                let installResult: Result<Void, Error>
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try installer.install(
                            downloaded: downloaded,
                            release: release,
                            plan: plan,
                            expectation: expectation,
                            publicKeyBase64: publicKey,
                            cancellation: cancellation
                        )
                    }.value
                    installResult = .success(())
                } catch {
                    installResult = .failure(error)
                }

                guard self.activeDownloadID == id, !Task.isCancelled else {
                    if case .failure = installResult {
                        try? FileManager.default.removeItem(at: plan.stagingDirectory)
                    }
                    return
                }

                switch installResult {
                case .success:
                    self.downloadTask = nil
                    self.activeDownloadID = nil
                    self.activeDownloadDirectory = nil
                    self.activeCancellation = nil
                    self.state.phase = .installing(release)
                    self.notify()
                    _ = try? self.settingsStore.setLastUpdatedToVersion(release.version.description)
                    try? await Task.sleep(for: .milliseconds(400))
                    NSApp.terminate(nil)
                case .failure(let error):
                    self.downloadTask = nil
                    self.activeDownloadID = nil
                    self.activeCancellation = nil
                    let keepZip = self.downloadedFileForError(error, zipURL: downloaded.zipURL)
                    if keepZip == nil {
                        try? FileManager.default.removeItem(at: directory)
                        self.activeDownloadDirectory = nil
                    } else {
                        self.activeDownloadDirectory = directory
                    }
                    self.state.phase = .failed(release, message: self.describe(error), downloadedFile: keepZip)
                    self.notify()
                }
            } catch {
                try? FileManager.default.removeItem(at: directory)
                guard let self else { return }
                guard self.activeDownloadID == id else { return }
                self.downloadTask = nil
                self.activeDownloadID = nil
                self.activeDownloadDirectory = nil
                self.activeCancellation = nil
                if Task.isCancelled || Self.isCancellation(error) {
                    self.state.restoreAvailableAfterCancel(release)
                } else {
                    self.state.phase = .failed(release, message: self.describe(error), downloadedFile: nil)
                }
                self.notify()
            }
        }
    }

    func cancelDownload() {
        let release: ReleaseInfo
        switch state.phase {
        case .downloading(let current, _), .verifying(let current):
            release = current
        default:
            return
        }
        guard let cancellation = activeCancellation, cancellation.cancel() else {
            return
        }
        let directory = activeDownloadDirectory
        activeDownloadID = nil
        activeDownloadDirectory = nil
        activeCancellation = nil
        downloadTask?.cancel()
        downloadTask = nil
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        state.restoreAvailableAfterCancel(release)
        notify()
    }

    func clearLastUpdatedBanner() {
        guard state.lastUpdatedToVersion != nil else { return }
        state.lastUpdatedToVersion = nil
        notify()
    }

    func seedLastUpdatedVersion(_ version: String?) {
        guard state.lastUpdatedToVersion != version else { return }
        state.lastUpdatedToVersion = version
        notify()
    }

    func hasKnownAvailableUpdate() -> Bool {
        state.hasPendingUpdate
    }

    func menuTitle() -> String {
        state.menuTitle
    }

    private func updateDownloadProgress(id: UUID, release: ReleaseInfo, progress: Double) {
        guard activeDownloadID == id else { return }
        guard case .downloading(let current, _) = state.phase, current.version == release.version else { return }
        state.phase = .downloading(current, progress: max(0, min(1, progress)))
        notify()
    }

    private func finishSuccess(_ release: ReleaseInfo, manual: Bool) {
        phaseBeforeCheck = nil
        let checkedAt = now()
        _ = try? settingsStore.setLastUpdateCheckAt(checkedAt.timeIntervalSince1970)
        state.lastCheckedAt = checkedAt
        switch UpdateEvaluator.evaluate(
            current: currentVersion,
            release: release,
            skippedVersion: state.skippedVersion
        ) {
        case .upToDate(let current):
            state.phase = .upToDate(version: current.description)
            notify()
        case .available(let release, let skipped):
            state.phase = .available(release, skipped: skipped)
            notify()
            if !manual && UpdateAlertPolicy.shouldAutoNotify(
                release: release,
                skippedVersion: state.skippedVersion,
                notifiedVersion: settingsStore.load().notifiedUpdateVersion
            ) {
                _ = try? settingsStore.setNotifiedUpdateVersion(release.version.description)
                presentUpdateAlert(release)
            }
        }
    }

    private func finishFailure(_ error: Error, manual: Bool) {
        if manual {
            state.phase = .failed(nil, message: describe(error), downloadedFile: nil)
        } else {
            state.phase = phaseBeforeCheck ?? .idle
        }
        phaseBeforeCheck = nil
        notify()
    }

    private func finishCheckCancelled() {
        state.phase = phaseBeforeCheck ?? .idle
        phaseBeforeCheck = nil
        notify()
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    private func describe(_ error: Error) -> String {
        if let updateError = error as? UpdateCheckError {
            switch updateError {
            case .httpStatus(let code):
                return "GitHub 返回 HTTP \(code)"
            case .missingUpdateAsset:
                return "发布缺少更新包资产"
            case .invalidDigest:
                return "发布缺少有效的 SHA-256 摘要"
            case .missingSignature:
                return "发布缺少签名文件"
            case .invalidDownloadURL:
                return "下载地址不可信"
            default:
                return "GitHub 返回的发布信息异常"
            }
        }
        if let installError = error as? UpdateInstallError {
            switch installError {
            case .unsafeArchiveEntry:
                return "更新包包含不安全的路径"
            case .digestMismatch:
                return "更新包完整性校验失败"
            case .missingSignature:
                return "发布缺少签名文件"
            case .signatureInvalid:
                return "更新包签名校验失败"
            case .verificationFailed:
                return "新版本校验失败"
            case .extractionFailed:
                return "解压更新包失败"
            case .helperLaunchFailed:
                return "启动更新助手失败"
            }
        }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled { return "已取消" }
            return "网络不可用或超时"
        }
        if error is CancellationError { return "已取消" }
        return error.localizedDescription
    }

    private func presentUpdateAlert(_ release: ReleaseInfo) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "发现新版本 v\(release.version)"
        let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = ReleaseNotesMarkdown.plainText(from: notes)
        alert.informativeText = summary.isEmpty ? "轻跳 Hop v\(release.version) 已发布。" : String(summary.prefix(300))
        alert.addButton(withTitle: "下载并安装")
        alert.addButton(withTitle: "稍后")
        if alert.runModal() == .alertFirstButtonReturn {
            onOpenSettings?()
            downloadAndInstall(release)
        }
    }

    private func detectInstallObstacle() -> InstallObstacle? {
        InstallObstacleDetector.detect(
            appURL: Bundle.main.bundleURL,
            isWritable: { FileManager.default.isWritableFile(atPath: $0.path) },
            isReadOnlyVolume: { url in
                (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false
            }
        )
    }

    private func currentArchitecture() -> String {
        if let executableURL = Bundle.main.executableURL,
           let architecture = SystemArchitectureProvider.architecture(ofExecutableAt: executableURL) {
            return architecture
        }
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return ""
        #endif
    }

    private func downloadedFileForError(_ error: Error, zipURL: URL) -> URL? {
        guard let installError = error as? UpdateInstallError else { return nil }
        switch installError {
        case .digestMismatch, .missingSignature, .signatureInvalid:
            return nil
        case .unsafeArchiveEntry, .verificationFailed, .extractionFailed, .helperLaunchFailed:
            return zipURL
        }
    }

    private func cleanupActiveDownloadDirectory() {
        if let directory = activeDownloadDirectory {
            try? FileManager.default.removeItem(at: directory)
            activeDownloadDirectory = nil
        }
    }

    private func notify() {
        onStateChange?(state)
        onMenuTitleChange?(state.menuTitle)
    }

    @objc private func launchCheckTimerFired() {
        launchTimer = nil
        guard state.autoCheckEnabled, state.canStartCheck,
              UpdateSchedule.isDue(lastCheck: state.lastCheckedAt, now: now()) else { return }
        checkNow(manual: false)
    }

    @objc private func hourlyTimerFired() {
        guard state.autoCheckEnabled, state.canStartCheck,
              UpdateSchedule.isDue(lastCheck: state.lastCheckedAt, now: now()) else { return }
        checkNow(manual: false)
    }
}
