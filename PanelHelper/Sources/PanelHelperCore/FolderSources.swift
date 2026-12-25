import AppKit
import ApplicationServices
import Darwin
import Foundation

public struct FolderResolution: Equatable {
    public let folderURL: URL?
    public let source: FolderSourceKind
    public let fallback: Bool
    public let description: String

    public init(folderURL: URL?, source: FolderSourceKind, fallback: Bool, description: String) {
        self.folderURL = folderURL
        self.source = source
        self.fallback = fallback
        self.description = description
    }
}

public struct SharedFolderState: Codable, Equatable {
    public var path: String
    public var updatedAt: Double?

    public init(path: String, updatedAt: Double? = nil) {
        self.path = path
        self.updatedAt = updatedAt
    }
}

public final class SharedFolderBridge {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else if let env = ProcessInfo.processInfo.environment["PANEL_HELPER_SHARED_FOLDER_FILE"], !env.isEmpty {
            self.fileURL = URL(fileURLWithPath: env)
        } else {
            self.fileURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/com.liuzhon4.hop/shared-folder.json")
        }
    }

    public func currentFolderURL() -> URL? {
        guard let data = try? Data(contentsOf: fileURL),
              let state = try? JSONDecoder().decode(SharedFolderState.self, from: data),
              !state.path.isEmpty else {
            return nil
        }
        let url = URL(fileURLWithPath: state.path).standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        return url
    }

    public func publish(folderPath: String) throws {
        let state = SharedFolderState(path: folderPath, updatedAt: Date().timeIntervalSince1970)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }
}

public enum FinderPathResolver {
    public static func deepestDirectoryCandidate(
        from resolvedPaths: [String],
        isDirectory: (String) -> Bool
    ) -> String? {
        let canonical = Set(resolvedPaths.compactMap { path -> String? in
            let standardized = FinderPathResolver.canonicalPath(path)
            return isDirectory(standardized) ? standardized : nil
        })
        guard !canonical.isEmpty else { return nil }
        let sorted = canonical.sorted { $0.count > $1.count }
        guard let deepest = sorted.first else { return nil }
        if canonical.filter({ $0.count == deepest.count }).count != 1 { return nil }
        for other in sorted.dropFirst() {
            if deepest == other { continue }
            let prefix = other.hasSuffix("/") ? other : other + "/"
            if !deepest.hasPrefix(prefix) { return nil }
        }
        return deepest
    }

    private static func canonicalPath(_ path: String) -> String {
        if let resolved = realpath(path, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        return URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }
}

public protocol FinderFolderReading {
    func folderURLs() -> [URL]
}

public final class FinderFolderReader: FinderFolderReading {
    private static let maxWindows = 16
    private static let maxNodesPerWindow = 700
    private static let maxDepth = 12

    public init() {}

    public func folderURLs() -> [URL] {
        RunLoop.current.run(mode: .default, before: Date())
        guard let finder = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.finder" }) else {
            return []
        }
        let application = AXUIElementCreateApplication(finder.processIdentifier)
        let focused = axElement(axValue(application, kAXFocusedWindowAttribute as String))
        let windows = axElements(axValue(application, kAXWindowsAttribute as String))
            .filter(isFinderWindow)
        var ordered: [AXUIElement] = []
        if let focused, isFinderWindow(focused) {
            ordered.append(focused)
        }
        for window in windows where !ordered.contains(where: { CFEqual($0, window) }) {
            ordered.append(window)
        }
        var seen = Set<String>()
        var result: [URL] = []
        for window in ordered.prefix(Self.maxWindows) {
            guard let path = directoryPath(in: window), seen.insert(path).inserted else { continue }
            result.append(URL(fileURLWithPath: path))
        }
        return result
    }

    private func isFinderWindow(_ element: AXUIElement) -> Bool {
        axString(element, kAXRoleAttribute as String) == "AXWindow"
            && axString(element, kAXIdentifierAttribute as String) == "FinderWindow"
    }

    private func directoryPath(in window: AXUIElement) -> String? {
        var queue: [(AXUIElement, Int)] = [(window, 0)]
        var visited = 0
        var paths: [String] = []
        while !queue.isEmpty && visited < Self.maxNodesPerWindow {
            let (element, depth) = queue.removeFirst()
            visited += 1
            let role = axString(element, kAXRoleAttribute as String) ?? ""
            if role == "AXStaticText", let rawURL = axURLString(element, attribute: "AXURL"),
               let resolved = URL(string: rawURL)?.standardizedFileURL.resolvingSymlinksInPath().path {
                paths.append(resolved)
            }
            let fileRoles: Set<String> = ["AXOutline", "AXRow", "AXCell", "AXTable"]
            if depth < Self.maxDepth, !fileRoles.contains(role) {
                for child in axElements(axValue(element, kAXChildrenAttribute as String)) {
                    queue.append((child, depth + 1))
                }
            }
        }
        return FinderPathResolver.deepestDirectoryCandidate(from: paths, isDirectory: { path in
            var isDirectory = ObjCBool(false)
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        })
    }

    private func axValue(_ element: AXUIElement, _ attribute: String) -> Any? {
        var raw: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success ? raw : nil
    }

    private func axString(_ element: AXUIElement, _ attribute: String) -> String? {
        axValue(element, attribute) as? String
    }

    private func axElement(_ raw: Any?) -> AXUIElement? {
        guard let raw else { return nil }
        let cf = raw as CFTypeRef
        guard CFGetTypeID(cf) == AXUIElementGetTypeID() else { return nil }
        return (cf as! AXUIElement)
    }

    private func axElements(_ raw: Any?) -> [AXUIElement] {
        guard let raw, let array = raw as? [Any] else { return [] }
        return array.compactMap(axElement)
    }

    private func axURLString(_ element: AXUIElement, attribute: String) -> String? {
        guard let raw = axValue(element, attribute) else { return nil }
        if let string = raw as? String { return string }
        if let url = raw as? NSURL { return url.absoluteString }
        if let url = raw as? URL { return url.absoluteString }
        return nil
    }
}

public final class FolderSourceResolver {
    private let settingsStore: SettingsStore
    private let finderReader: FinderFolderReading
    private let sharedBridge: SharedFolderBridge

    public init(
        settingsStore: SettingsStore,
        finderReader: FinderFolderReading = FinderFolderReader(),
        sharedBridge: SharedFolderBridge = SharedFolderBridge()
    ) {
        self.settingsStore = settingsStore
        self.finderReader = finderReader
        self.sharedBridge = sharedBridge
    }

    public func resolve(
        settings: HelperSettings,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> FolderResolution {
        let manual = settingsStore.manualFolderURL(settings: settings, environment: environment)
        switch settings.folderSourceKind {
        case .manual:
            return FolderResolution(folderURL: manual, source: .manual, fallback: false, description: "手动目录")
        case .finder:
            if let url = finderReader.folderURLs().first {
                return FolderResolution(folderURL: url, source: .finder, fallback: false, description: "Finder 最后窗口")
            }
            return FolderResolution(folderURL: manual, source: .manual, fallback: true, description: "Finder 不可用（手动回退）")
        case .shared:
            if let url = sharedBridge.currentFolderURL() {
                return FolderResolution(folderURL: url, source: .shared, fallback: false, description: "共享文件（文件管理器）")
            }
            return FolderResolution(folderURL: manual, source: .manual, fallback: true, description: "共享文件不可用（手动回退）")
        }
    }

    public func resolveFinderTargets() -> [URL] {
        finderReader.folderURLs()
    }
}
