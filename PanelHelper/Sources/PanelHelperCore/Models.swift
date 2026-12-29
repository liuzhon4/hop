import Foundation
import PanelProbeCore

public struct PanelObservation: Equatable {
    public let token: GenerationToken
    public let bundleIdentifier: String
    public let processIdentifier: Int32
    public let appName: String
    public let windowNumber: Int
    public let frame: CGRect
    public let directory: ExternalDirectoryEvidence

    public init(
        token: GenerationToken,
        bundleIdentifier: String,
        processIdentifier: Int32,
        appName: String,
        windowNumber: Int,
        frame: CGRect,
        directory: ExternalDirectoryEvidence
    ) {
        self.token = token
        self.bundleIdentifier = bundleIdentifier
        self.processIdentifier = processIdentifier
        self.appName = appName
        self.windowNumber = windowNumber
        self.frame = frame
        self.directory = directory
    }
}

public enum FolderCheckResult: Equatable {
    case ok
    case empty
    case missing
}

public enum FolderInspector {
    public static func inspect(_ url: URL) -> FolderCheckResult {
        var isDirectory = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return .missing
        }
        do {
            let items = try FileManager.default.contentsOfDirectory(atPath: url.path)
            return items.isEmpty ? .empty : .ok
        } catch {
            return .missing
        }
    }
}

public struct FloatingContent: Equatable {
    public let visible: Bool
    public let folderPath: String
    public let folderName: String
    public let statusText: String
    public let canLocate: Bool
    public let canCopy: Bool
    public let panelFrameTopLeft: CGRect?

    public init(
        visible: Bool,
        folderPath: String,
        folderName: String,
        statusText: String,
        canLocate: Bool,
        canCopy: Bool,
        panelFrameTopLeft: CGRect?
    ) {
        self.visible = visible
        self.folderPath = folderPath
        self.folderName = folderName
        self.statusText = statusText
        self.canLocate = canLocate
        self.canCopy = canCopy
        self.panelFrameTopLeft = panelFrameTopLeft
    }
}

public enum FloatingContentBuilder {
    public static func make(
        observation: PanelObservation?,
        folderURL: URL?,
        folderCheck: FolderCheckResult,
        axTrusted: Bool,
        isNavigating: Bool,
        message: String?,
        locateSuppressed: Bool = false
    ) -> FloatingContent {
        let folderPath = folderURL?.path ?? ""
        let folderName = folderURL?.lastPathComponent ?? "未选择目录"
        guard let observation else {
            return FloatingContent(
                visible: false, folderPath: folderPath, folderName: folderName,
                statusText: "", canLocate: false, canCopy: false, panelFrameTopLeft: nil
            )
        }
        var status: String
        var canLocate: Bool
        var canCopy: Bool
        if !axTrusted {
            status = "需要辅助功能权限"
            canLocate = false
            canCopy = folderURL != nil && folderCheck != .missing
        } else if folderURL == nil || folderCheck == .missing {
            status = "请先选择当前目录"
            canLocate = false
            canCopy = false
        } else if folderCheck == .empty {
            status = "目录为空，仍可跳转"
            canLocate = true
            canCopy = true
        } else if canonical(observation.directory.directoryPath) == canonical(folderURL?.path) {
            status = "已在该目录"
            canLocate = false
            canCopy = true
        } else {
            status = message ?? "可定位"
            canLocate = true
            canCopy = true
        }
        if isNavigating {
            status = "定位中…"
            canLocate = false
            canCopy = false
        }
        if locateSuppressed {
            canLocate = false
        }
        return FloatingContent(
            visible: true,
            folderPath: folderPath,
            folderName: folderName,
            statusText: status,
            canLocate: canLocate,
            canCopy: canCopy,
            panelFrameTopLeft: observation.frame
        )
    }

    private static func canonical(_ path: String?) -> String? {
        path.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path }
    }
}
