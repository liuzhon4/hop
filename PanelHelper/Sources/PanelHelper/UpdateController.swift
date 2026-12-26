import AppKit
import Foundation
import PanelHelperCore

@MainActor
final class UpdateController: NSObject {
    enum Result: Equatable {
        case upToDate(version: String)
        case available(ReleaseInfo, skipped: Bool)
        case failed(message: String)
    }

    struct State: Equatable {
        var isChecking: Bool = false
        var lastCheckedAt: Date?
        var result: Result?
        var skippedVersion: String?
        var autoCheckEnabled: Bool = true
    }

    private(set) var state: State
    var onStateChange: ((State) -> Void)?
    var onMenuTitleChange: ((String) -> Void)?

    private let fetch: @Sendable () async throws -> ReleaseInfo
    private let settingsStore: SettingsStore
    private let currentVersion: SemanticVersion
    private let now: () -> Date
    private let openURL: (URL) -> Void
    private var launchTimer: Timer?
    private var repeatingTimer: Timer?

    init(
        fetch: @escaping @Sendable () async throws -> ReleaseInfo,
        settingsStore: SettingsStore,
        currentVersion: SemanticVersion,
        now: @escaping () -> Date = Date.init,
        openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) {
        self.fetch = fetch
        self.settingsStore = settingsStore
        self.currentVersion = currentVersion
        self.now = now
        self.openURL = openURL
        let settings = settingsStore.load()
        state = State(
            isChecking: false,
            lastCheckedAt: settings.lastUpdateCheckAt.map { Date(timeIntervalSince1970: $0) },
            result: nil,
            skippedVersion: settings.skippedUpdateVersion,
            autoCheckEnabled: settings.autoCheckUpdates
        )
        super.init()
    }

    func start() {
        stop()
        if state.autoCheckEnabled && UpdateSchedule.isDue(lastCheck: state.lastCheckedAt, now: now()) {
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
    }

    func setAutoCheckEnabled(_ enabled: Bool) {
        _ = try? settingsStore.setAutoCheckUpdates(enabled)
        state.autoCheckEnabled = enabled
        onStateChange?(state)
        onMenuTitleChange?(menuTitle())
    }

    func checkNow(manual: Bool = true) {
        guard !state.isChecking else { return }
        state.isChecking = true
        onStateChange?(state)
        let fetch = self.fetch
        Task { @MainActor [weak self] in
            do {
                let release = try await fetch()
                self?.finishSuccess(release, manual: manual)
            } catch {
                self?.finishFailure(error, manual: manual)
            }
        }
    }

    func skip(_ release: ReleaseInfo) {
        _ = try? settingsStore.setSkippedUpdateVersion(release.version.description)
        state.skippedVersion = release.version.description
        if case .available(let current, _) = state.result, current.version == release.version {
            state.result = .available(current, skipped: true)
        }
        onStateChange?(state)
        onMenuTitleChange?(menuTitle())
    }

    func unskip() {
        _ = try? settingsStore.setSkippedUpdateVersion(nil)
        state.skippedVersion = nil
        if case .available(let current, _) = state.result {
            state.result = .available(current, skipped: false)
        }
        onStateChange?(state)
        onMenuTitleChange?(menuTitle())
    }

    func hasKnownAvailableUpdate() -> Bool {
        if case .available(_, skipped: false) = state.result {
            return true
        }
        return false
    }

    func menuTitle() -> String {
        if case .available(let release, skipped: false) = state.result {
            return "有新版本 v\(release.version)…"
        }
        return "检查更新…"
    }

    private func finishSuccess(_ release: ReleaseInfo, manual: Bool) {
        let checkedAt = now()
        _ = try? settingsStore.setLastUpdateCheckAt(checkedAt.timeIntervalSince1970)
        state.lastCheckedAt = checkedAt
        switch UpdateEvaluator.evaluate(
            current: currentVersion,
            release: release,
            skippedVersion: state.skippedVersion
        ) {
        case .upToDate(let current):
            state.result = .upToDate(version: current.description)
        case .available(let release, let skipped):
            state.result = .available(release, skipped: skipped)
            if !manual && UpdateAlertPolicy.shouldAutoNotify(
                release: release,
                skippedVersion: state.skippedVersion,
                notifiedVersion: settingsStore.load().notifiedUpdateVersion
            ) {
                _ = try? settingsStore.setNotifiedUpdateVersion(release.version.description)
                presentUpdateAlert(release)
            }
        }
        state.isChecking = false
        onStateChange?(state)
        onMenuTitleChange?(menuTitle())
    }

    private func finishFailure(_ error: Error, manual: Bool) {
        if manual {
            state.result = .failed(message: describe(error))
        }
        state.isChecking = false
        onStateChange?(state)
        onMenuTitleChange?(menuTitle())
    }

    private func describe(_ error: Error) -> String {
        if let updateError = error as? UpdateCheckError {
            switch updateError {
            case .httpStatus(let code):
                return "GitHub 返回 HTTP \(code)"
            default:
                return "GitHub 返回的发布信息异常"
            }
        }
        if error is URLError {
            return "网络不可用或超时"
        }
        return error.localizedDescription
    }

    private func presentUpdateAlert(_ release: ReleaseInfo) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "发现新版本 v\(release.version)"
        let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        alert.informativeText = notes.isEmpty ? "轻跳 Hop v\(release.version) 已发布。" : String(notes.prefix(300))
        alert.addButton(withTitle: "前往下载")
        alert.addButton(withTitle: "稍后")
        if alert.runModal() == .alertFirstButtonReturn {
            openURL(release.releasePageURL)
        }
    }

    @objc private func launchCheckTimerFired() {
        launchTimer = nil
        guard state.autoCheckEnabled, UpdateSchedule.isDue(lastCheck: state.lastCheckedAt, now: now()) else { return }
        checkNow(manual: false)
    }

    @objc private func hourlyTimerFired() {
        guard state.autoCheckEnabled, !state.isChecking,
              UpdateSchedule.isDue(lastCheck: state.lastCheckedAt, now: now()) else { return }
        checkNow(manual: false)
    }
}
