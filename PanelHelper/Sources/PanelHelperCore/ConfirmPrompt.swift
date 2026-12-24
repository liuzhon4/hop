import CoreGraphics
import Foundation

public struct ConfirmPromptContent: Equatable {
    public let visible: Bool
    public let question: String
    public let targetPath: String
    public let targetFolderName: String
    public let statusText: String
    public let canConfirm: Bool
    public let canDismiss: Bool
    public let isNavigating: Bool
    public let panelFrameTopLeft: CGRect?

    public init(
        visible: Bool,
        question: String,
        targetPath: String,
        targetFolderName: String,
        statusText: String,
        canConfirm: Bool,
        canDismiss: Bool,
        isNavigating: Bool,
        panelFrameTopLeft: CGRect?
    ) {
        self.visible = visible
        self.question = question
        self.targetPath = targetPath
        self.targetFolderName = targetFolderName
        self.statusText = statusText
        self.canConfirm = canConfirm
        self.canDismiss = canDismiss
        self.isNavigating = isNavigating
        self.panelFrameTopLeft = panelFrameTopLeft
    }
}

public enum ConfirmPromptBuilder {
    public static let question = "是否跳转到最近访问的路径？"

    public static func make(
        observation: PanelObservation?,
        folderURL: URL?,
        folderCheck: FolderCheckResult,
        axTrusted: Bool,
        isNavigating: Bool,
        consumedToken: Bool,
        resolvedToken: Bool,
        dismissedTargetPath: String?,
        lastFailureMessage: String?
    ) -> ConfirmPromptContent {
        let folderPath = folderURL?.path ?? ""
        let folderName = folderURL?.lastPathComponent ?? ""
        func hidden() -> ConfirmPromptContent {
            ConfirmPromptContent(
                visible: false,
                question: question,
                targetPath: folderPath,
                targetFolderName: folderName,
                statusText: "",
                canConfirm: false,
                canDismiss: false,
                isNavigating: isNavigating,
                panelFrameTopLeft: nil
            )
        }
        func visible(status: String, canConfirm: Bool, canDismiss: Bool, navigating: Bool = false) -> ConfirmPromptContent {
            ConfirmPromptContent(
                visible: true,
                question: question,
                targetPath: folderPath,
                targetFolderName: folderName,
                statusText: status,
                canConfirm: canConfirm,
                canDismiss: canDismiss,
                isNavigating: navigating,
                panelFrameTopLeft: observation?.frame
            )
        }

        guard let observation, axTrusted, let folderURL, folderCheck != .missing else {
            return hidden()
        }
        if isNavigating {
            return visible(status: "跳转中…", canConfirm: false, canDismiss: false, navigating: true)
        }
        if let lastFailureMessage, !lastFailureMessage.isEmpty {
            return visible(status: lastFailureMessage, canConfirm: false, canDismiss: true)
        }
        if consumedToken || resolvedToken {
            return hidden()
        }
        let targetCanonical = canonical(folderURL.path)
        if let dismissedTargetPath, canonical(dismissedTargetPath) == targetCanonical {
            return hidden()
        }
        if folderCheck == .empty {
            return visible(status: "目录为空，暂不支持跳转", canConfirm: false, canDismiss: true)
        }
        if canonical(observation.directory.directoryPath) == targetCanonical {
            return visible(status: "当前已在目标目录", canConfirm: false, canDismiss: true)
        }
        return visible(status: "", canConfirm: true, canDismiss: true)
    }

    private static func canonical(_ path: String?) -> String? {
        path.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path }
    }
}
