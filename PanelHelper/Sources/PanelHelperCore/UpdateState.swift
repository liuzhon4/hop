import Foundation

public struct UpdateState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case checking
        case upToDate(version: String)
        case available(ReleaseInfo, skipped: Bool)
        case downloading(ReleaseInfo, progress: Double)
        case verifying(ReleaseInfo)
        case installing(ReleaseInfo)
        case failed(ReleaseInfo?, message: String, downloadedFile: URL?)
    }

    public var phase: Phase
    public var lastCheckedAt: Date?
    public var skippedVersion: String?
    public var autoCheckEnabled: Bool
    public var lastUpdatedToVersion: String?

    public init() {
        phase = .idle
        lastCheckedAt = nil
        skippedVersion = nil
        autoCheckEnabled = true
        lastUpdatedToVersion = nil
    }

    public var canStartCheck: Bool {
        switch phase {
        case .idle, .upToDate:
            return true
        case .available(_, let skipped):
            return skipped
        case .failed(let release, _, _):
            return release == nil
        case .checking, .downloading, .verifying, .installing:
            return false
        }
    }

    public var hasPendingUpdate: Bool {
        switch phase {
        case .available(_, let skipped):
            return !skipped
        case .downloading, .verifying, .installing:
            return true
        case .failed(let release, _, _):
            return release != nil
        case .idle, .checking, .upToDate:
            return false
        }
    }

    public var isBusy: Bool {
        switch phase {
        case .checking, .downloading, .verifying, .installing:
            return true
        case .idle, .upToDate, .available, .failed:
            return false
        }
    }

    public var menuTitle: String {
        switch phase {
        case .available(let release, let skipped) where !skipped:
            return "有新版本 v\(release.version)…"
        case .downloading(_, let progress):
            let percent = max(0, min(100, Int((progress * 100).rounded(.down))))
            return "正在下载更新… \(percent)%"
        case .verifying, .installing:
            return "正在安装更新…"
        case .failed(let release, _, _) where release != nil:
            return "更新失败（点击查看）"
        default:
            return "检查更新…"
        }
    }

    public mutating func restoreAvailableAfterCancel(_ release: ReleaseInfo) {
        phase = .available(release, skipped: skippedVersion == release.version.description)
    }
}

public enum LaunchPresentation: Equatable, Sendable {
    case none
    case permissionsGuide
    case updateSuccess(version: String)
}

public enum LaunchPresentationPolicy {
    public static func decide(
        firstRun: Bool,
        versionChanged: Bool,
        authorized: Bool,
        updatedVersionMatches: Bool,
        currentVersion: String
    ) -> LaunchPresentation {
        if !authorized && (firstRun || versionChanged) {
            return .permissionsGuide
        }
        if updatedVersionMatches {
            return .updateSuccess(version: currentVersion)
        }
        return .none
    }
}
