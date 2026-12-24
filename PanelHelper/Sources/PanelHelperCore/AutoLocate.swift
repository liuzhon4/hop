import Foundation
import PanelProbeCore

public enum AutoLocateDecision: Equatable {
    case trigger
    case skipNoPanel
    case skipAppDisabled
    case skipNotEnabled
    case skipAlreadyAttempted
    case skipPermission
    case skipFolderMissing
    case skipFolderEmpty
    case skipAlreadyAtTarget

    public var skipReason: String? {
        switch self {
        case .trigger:
            return nil
        case .skipNoPanel:
            return "no_panel"
        case .skipAppDisabled:
            return "app_disabled"
        case .skipNotEnabled:
            return "not_enabled"
        case .skipAlreadyAttempted:
            return "already_attempted"
        case .skipPermission:
            return "permission"
        case .skipFolderMissing:
            return "folder_missing"
        case .skipFolderEmpty:
            return "folder_empty"
        case .skipAlreadyAtTarget:
            return "already_at_target"
        }
    }
}

public enum AutoLocatePolicy {
    public static func tokenKey(_ token: GenerationToken) -> String {
        token.panelNonce
    }

    public static func decide(
        observation: PanelObservation?,
        folderURL: URL?,
        folderCheck: FolderCheckResult,
        axTrusted: Bool,
        settings: HelperSettings,
        attemptedTokenKeys: Set<String>
    ) -> AutoLocateDecision {
        guard let observation else { return .skipNoPanel }
        guard !settings.disabledBundleIDs.contains(observation.bundleIdentifier) else { return .skipAppDisabled }
        guard settings.autoLocateBundleIDs.contains(observation.bundleIdentifier) else { return .skipNotEnabled }
        guard !attemptedTokenKeys.contains(tokenKey(observation.token)) else { return .skipAlreadyAttempted }
        guard axTrusted else { return .skipPermission }
        guard let folderURL, folderCheck != .missing else { return .skipFolderMissing }
        guard folderCheck != .empty else { return .skipFolderEmpty }
        let current = observation.directory.directoryPath.map {
            URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path
        }
        let target = URL(fileURLWithPath: folderURL.path).standardizedFileURL.resolvingSymlinksInPath().path
        if current == target { return .skipAlreadyAtTarget }
        return .trigger
    }
}

public final class AttemptedTokenStore {
    public let fileURL: URL
    private let maximumCount: Int
    private var keys: [String]

    public init(directory: URL, maximumCount: Int = 300) {
        self.fileURL = directory.appendingPathComponent("auto-attempted-tokens.json")
        self.maximumCount = maximumCount
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            self.keys = decoded
        } else {
            self.keys = []
        }
    }

    public var allKeys: [String] { keys }

    public func contains(_ token: GenerationToken) -> Bool {
        keys.contains(AutoLocatePolicy.tokenKey(token))
    }

    public func record(_ token: GenerationToken) {
        let key = AutoLocatePolicy.tokenKey(token)
        guard !keys.contains(key) else { return }
        keys.append(key)
        if keys.count > maximumCount {
            keys.removeFirst(keys.count - maximumCount)
        }
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(keys) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}

public struct OutcomeCounts: Codable, Equatable {
    public var attempted: Int = 0
    public var succeeded: Int = 0
    public var alreadyAtTarget: Int = 0
    public var aborted: Int = 0
    public var unverified: Int = 0

    public init() {}

    public mutating func record(_ state: NavigationOutcomeState) {
        attempted += 1
        switch state {
        case .succeeded:
            succeeded += 1
        case .alreadyAtTarget:
            alreadyAtTarget += 1
        case .aborted:
            aborted += 1
        case .unverified:
            unverified += 1
        }
    }
}

public struct BundleStats: Codable, Equatable {
    public var manual = OutcomeCounts()
    public var auto = OutcomeCounts()
    public var copyPath: Int = 0
    public var autoSkipped: [String: Int] = [:]

    public init() {}
}

public struct HelperStats: Codable, Equatable {
    public var bundles: [String: BundleStats] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case bundles
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bundles = try container.decodeIfPresent([String: BundleStats].self, forKey: .bundles) ?? [:]
    }

    public mutating func recordNavigation(bundleIdentifier: String, trigger: String, state: NavigationOutcomeState) {
        var bundle = bundles[bundleIdentifier] ?? BundleStats()
        if trigger == "auto" {
            bundle.auto.record(state)
        } else {
            bundle.manual.record(state)
        }
        bundles[bundleIdentifier] = bundle
    }

    public mutating func recordAutoSkip(bundleIdentifier: String, reason: String) {
        var bundle = bundles[bundleIdentifier] ?? BundleStats()
        bundle.autoSkipped[reason, default: 0] += 1
        bundles[bundleIdentifier] = bundle
    }

    public mutating func recordCopy(bundleIdentifier: String) {
        var bundle = bundles[bundleIdentifier] ?? BundleStats()
        bundle.copyPath += 1
        bundles[bundleIdentifier] = bundle
    }

    public func summaryText() -> String {
        if bundles.isEmpty { return "暂无统计数据" }
        var lines: [String] = []
        for (bundle, stats) in bundles.sorted(by: { $0.key < $1.key }) {
            lines.append(bundle)
            lines.append("  手动: 尝试 \(stats.manual.attempted) 成功 \(stats.manual.succeeded) 已目标 \(stats.manual.alreadyAtTarget) 中止 \(stats.manual.aborted) 未验证 \(stats.manual.unverified)")
            lines.append("  自动: 尝试 \(stats.auto.attempted) 成功 \(stats.auto.succeeded) 已目标 \(stats.auto.alreadyAtTarget) 中止 \(stats.auto.aborted) 未验证 \(stats.auto.unverified)")
            if !stats.autoSkipped.isEmpty {
                let skipped = stats.autoSkipped.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ", ")
                lines.append("  自动跳过: \(skipped)")
            }
            lines.append("  复制路径: \(stats.copyPath)")
        }
        return lines.joined(separator: "\n")
    }
}

public final class StatsStore {
    public let fileURL: URL

    public init(directory: URL) {
        self.fileURL = directory.appendingPathComponent("stats.json")
    }

    public func load() -> HelperStats {
        guard let data = try? Data(contentsOf: fileURL),
              let stats = try? JSONDecoder().decode(HelperStats.self, from: data) else {
            return HelperStats()
        }
        return stats
    }

    public func save(_ stats: HelperStats) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(stats) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
