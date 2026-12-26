import Combine
import Foundation
import PanelHelperCore
import PanelProbeCore

@MainActor
final class SettingsViewModel: NSObject, ObservableObject {
    enum Tab: Hashable {
        case permissions
        case updates
        case about
    }

    @Published var selectedTab: Tab = .permissions
    @Published private(set) var status: AccessibilityStatus
    @Published private(set) var updateState: UpdateState
    @Published private(set) var signingKind: AppSigningKind
    let publicKeyConfigured: Bool
    let currentVersion: String

    var openSystemSettings: () -> Void
    var checkUpdates: () -> Void
    var setAutoCheck: (Bool) -> Void
    var skipUpdate: (ReleaseInfo) -> Void
    var unskipUpdate: () -> Void
    var downloadAndInstall: (ReleaseInfo) -> Void
    var cancelDownload: () -> Void
    var clearLastUpdatedBanner: () -> Void
    var revealInFinder: (URL) -> Void
    var openURL: (URL) -> Void

    private let statusProvider: () -> AccessibilityStatus
    private let updateStateProvider: () -> UpdateState
    private var timer: Timer?

    init(
        currentVersion: String,
        statusProvider: @escaping () -> AccessibilityStatus,
        signingKindProvider: @escaping () -> AppSigningKind,
        publicKeyConfigured: Bool,
        updateStateProvider: @escaping () -> UpdateState,
        openSystemSettings: @escaping () -> Void,
        checkUpdates: @escaping () -> Void,
        setAutoCheck: @escaping (Bool) -> Void,
        skipUpdate: @escaping (ReleaseInfo) -> Void,
        unskipUpdate: @escaping () -> Void,
        downloadAndInstall: @escaping (ReleaseInfo) -> Void,
        cancelDownload: @escaping () -> Void,
        clearLastUpdatedBanner: @escaping () -> Void,
        revealInFinder: @escaping (URL) -> Void,
        openURL: @escaping (URL) -> Void
    ) {
        self.currentVersion = currentVersion
        self.statusProvider = statusProvider
        self.signingKind = signingKindProvider()
        self.publicKeyConfigured = publicKeyConfigured
        self.updateStateProvider = updateStateProvider
        self.status = statusProvider()
        self.updateState = updateStateProvider()
        self.openSystemSettings = openSystemSettings
        self.checkUpdates = checkUpdates
        self.setAutoCheck = setAutoCheck
        self.skipUpdate = skipUpdate
        self.unskipUpdate = unskipUpdate
        self.downloadAndInstall = downloadAndInstall
        self.cancelDownload = cancelDownload
        self.clearLastUpdatedBanner = clearLastUpdatedBanner
        self.revealInFinder = revealInFinder
        self.openURL = openURL
        super.init()
    }

    func refreshStatus() {
        status = statusProvider()
    }

    func applyUpdateState(_ state: UpdateState) {
        updateState = state
    }

    func reveal(_ url: URL) {
        revealInFinder(url)
    }

    func startPolling() {
        refreshStatus()
        guard timer == nil else { return }
        let timer = Timer(
            timeInterval: 1,
            target: self,
            selector: #selector(pollTimerFired),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func setAutoCheckEnabled(_ enabled: Bool) {
        setAutoCheck(enabled)
    }

    @objc private func pollTimerFired() {
        refreshStatus()
    }
}
