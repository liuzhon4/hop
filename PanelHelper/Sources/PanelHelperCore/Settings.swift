import Foundation

public enum FolderSourceKind: String, Codable, CaseIterable {
    case manual
    case finder
    case shared

    public var displayName: String {
        switch self {
        case .manual: return "手动选择"
        case .finder: return "Finder 最后窗口"
        case .shared: return "共享文件（文件管理器）"
        }
    }
}

public struct HelperSettings: Codable, Equatable {
    public var currentFolderPath: String?
    public var logDetailedPaths: Bool
    public var autoLocateBundleIDs: [String]
    public var disabledBundleIDs: [String]
    public var folderSourceKind: FolderSourceKind
    public var onboardingShown: Bool
    public var autoCheckUpdates: Bool
    public var lastUpdateCheckAt: Double?
    public var skippedUpdateVersion: String?
    public var notifiedUpdateVersion: String?
    public var lastLaunchedVersion: String?
    public var lastUpdatedToVersion: String?

    public init(
        currentFolderPath: String? = nil,
        logDetailedPaths: Bool = false,
        autoLocateBundleIDs: [String] = [],
        disabledBundleIDs: [String] = [],
        folderSourceKind: FolderSourceKind = .manual,
        onboardingShown: Bool = false,
        autoCheckUpdates: Bool = true,
        lastUpdateCheckAt: Double? = nil,
        skippedUpdateVersion: String? = nil,
        notifiedUpdateVersion: String? = nil,
        lastLaunchedVersion: String? = nil,
        lastUpdatedToVersion: String? = nil
    ) {
        self.currentFolderPath = currentFolderPath
        self.logDetailedPaths = logDetailedPaths
        self.autoLocateBundleIDs = autoLocateBundleIDs
        self.disabledBundleIDs = disabledBundleIDs
        self.folderSourceKind = folderSourceKind
        self.onboardingShown = onboardingShown
        self.autoCheckUpdates = autoCheckUpdates
        self.lastUpdateCheckAt = lastUpdateCheckAt
        self.skippedUpdateVersion = skippedUpdateVersion
        self.notifiedUpdateVersion = notifiedUpdateVersion
        self.lastLaunchedVersion = lastLaunchedVersion
        self.lastUpdatedToVersion = lastUpdatedToVersion
    }

    private enum CodingKeys: String, CodingKey {
        case currentFolderPath
        case logDetailedPaths
        case autoLocateBundleIDs
        case disabledBundleIDs
        case folderSourceKind
        case onboardingShown
        case autoCheckUpdates
        case lastUpdateCheckAt
        case skippedUpdateVersion
        case notifiedUpdateVersion
        case lastLaunchedVersion
        case lastUpdatedToVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        currentFolderPath = try container.decodeIfPresent(String.self, forKey: .currentFolderPath)
        logDetailedPaths = try container.decodeIfPresent(Bool.self, forKey: .logDetailedPaths) ?? false
        autoLocateBundleIDs = try container.decodeIfPresent([String].self, forKey: .autoLocateBundleIDs) ?? []
        disabledBundleIDs = try container.decodeIfPresent([String].self, forKey: .disabledBundleIDs) ?? []
        let rawKind = try container.decodeIfPresent(String.self, forKey: .folderSourceKind) ?? FolderSourceKind.manual.rawValue
        folderSourceKind = FolderSourceKind(rawValue: rawKind) ?? .manual
        onboardingShown = try container.decodeIfPresent(Bool.self, forKey: .onboardingShown) ?? false
        autoCheckUpdates = try container.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? true
        lastUpdateCheckAt = try container.decodeIfPresent(Double.self, forKey: .lastUpdateCheckAt)
        skippedUpdateVersion = try container.decodeIfPresent(String.self, forKey: .skippedUpdateVersion)
        notifiedUpdateVersion = try container.decodeIfPresent(String.self, forKey: .notifiedUpdateVersion)
        lastLaunchedVersion = try container.decodeIfPresent(String.self, forKey: .lastLaunchedVersion)
        lastUpdatedToVersion = try container.decodeIfPresent(String.self, forKey: .lastUpdatedToVersion)
    }
}

public final class SettingsStore {
    public let directory: URL
    public let settingsURL: URL

    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else if let env = ProcessInfo.processInfo.environment["PANEL_HELPER_SETTINGS_DIR"], !env.isEmpty {
            self.directory = URL(fileURLWithPath: env, isDirectory: true)
        } else {
            self.directory = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/com.liuzhon4.hop", isDirectory: true)
        }
        self.settingsURL = self.directory.appendingPathComponent("settings.json")
    }

    public func load() -> HelperSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let settings = try? JSONDecoder().decode(HelperSettings.self, from: data) else {
            return HelperSettings()
        }
        return settings
    }

    @discardableResult
    public func save(_ settings: HelperSettings) throws -> HelperSettings {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: settingsURL, options: .atomic)
        return settings
    }

    @discardableResult
    public func setCurrentFolder(_ url: URL) throws -> HelperSettings {
        var settings = load()
        settings.currentFolderPath = url.standardizedFileURL.resolvingSymlinksInPath().path
        return try save(settings)
    }

    @discardableResult
    public func setAutoLocate(bundleIdentifier: String, enabled: Bool) throws -> HelperSettings {
        var settings = load()
        var ids = Set(settings.autoLocateBundleIDs)
        if enabled { ids.insert(bundleIdentifier) } else { ids.remove(bundleIdentifier) }
        settings.autoLocateBundleIDs = ids.sorted()
        return try save(settings)
    }

    @discardableResult
    public func setDisabled(bundleIdentifier: String, disabled: Bool) throws -> HelperSettings {
        var settings = load()
        var ids = Set(settings.disabledBundleIDs)
        if disabled { ids.insert(bundleIdentifier) } else { ids.remove(bundleIdentifier) }
        settings.disabledBundleIDs = ids.sorted()
        return try save(settings)
    }

    @discardableResult
    public func clearAutoLocate() throws -> HelperSettings {
        var settings = load()
        settings.autoLocateBundleIDs = []
        return try save(settings)
    }

    @discardableResult
    public func setFolderSourceKind(_ kind: FolderSourceKind) throws -> HelperSettings {
        var settings = load()
        settings.folderSourceKind = kind
        return try save(settings)
    }

    @discardableResult
    public func setOnboardingShown(_ shown: Bool) throws -> HelperSettings {
        var settings = load()
        settings.onboardingShown = shown
        return try save(settings)
    }

    @discardableResult
    public func setAutoCheckUpdates(_ enabled: Bool) throws -> HelperSettings {
        var settings = load()
        settings.autoCheckUpdates = enabled
        return try save(settings)
    }

    @discardableResult
    public func setLastUpdateCheckAt(_ timestamp: Double?) throws -> HelperSettings {
        var settings = load()
        settings.lastUpdateCheckAt = timestamp
        return try save(settings)
    }

    @discardableResult
    public func setSkippedUpdateVersion(_ version: String?) throws -> HelperSettings {
        var settings = load()
        settings.skippedUpdateVersion = version
        return try save(settings)
    }

    @discardableResult
    public func setNotifiedUpdateVersion(_ version: String?) throws -> HelperSettings {
        var settings = load()
        settings.notifiedUpdateVersion = version
        return try save(settings)
    }

    @discardableResult
    public func setLastLaunchedVersion(_ version: String?) throws -> HelperSettings {
        var settings = load()
        settings.lastLaunchedVersion = version
        return try save(settings)
    }

    @discardableResult
    public func setLastUpdatedToVersion(_ version: String?) throws -> HelperSettings {
        var settings = load()
        settings.lastUpdatedToVersion = version
        return try save(settings)
    }

    public func manualFolderURL(
        settings: HelperSettings,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> URL? {
        if let override = environment["PANEL_HELPER_FOLDER"], !override.isEmpty {
            return URL(fileURLWithPath: override).standardizedFileURL.resolvingSymlinksInPath()
        }
        if let path = settings.currentFolderPath, !path.isEmpty {
            return URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        }
        let documents = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents", isDirectory: true)
        var isDirectory = ObjCBool(false)
        if fileManager.fileExists(atPath: documents.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return documents
        }
        return fileManager.homeDirectoryForCurrentUser
    }

    public func folderURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> URL? {
        manualFolderURL(settings: load(), environment: environment, fileManager: fileManager)
    }
}
