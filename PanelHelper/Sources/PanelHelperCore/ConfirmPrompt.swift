import CoreGraphics
import Foundation

public enum ConfirmTargetState: Equatable {
    case ready
    case empty
    case alreadyAtTarget
}

public struct ConfirmTarget: Equatable {
    public let path: String
    public let folderName: String
    public let state: ConfirmTargetState

    public init(path: String, folderName: String, state: ConfirmTargetState) {
        self.path = path
        self.folderName = folderName
        self.state = state
    }
}

public struct ConfirmPromptContent: Equatable {
    public let visible: Bool
    public let question: String
    public let targetPath: String
    public let targetFolderName: String
    public let targets: [ConfirmTarget]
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
        targets: [ConfirmTarget],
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
        self.targets = targets
        self.statusText = statusText
        self.canConfirm = canConfirm
        self.canDismiss = canDismiss
        self.isNavigating = isNavigating
        self.panelFrameTopLeft = panelFrameTopLeft
    }
}

public enum ConfirmPromptBuilder {
    public static let question = "是否跳转到最近访问的路径？"

    public static func candidatesSignature(for paths: [String]) -> String {
        paths.map(canonical).compactMap { $0 }.sorted().joined(separator: "\n")
    }

    public static func make(
        observation: PanelObservation?,
        targets: [ConfirmTarget],
        selectedPath: String?,
        axTrusted: Bool,
        isNavigating: Bool,
        consumedToken: Bool,
        resolvedToken: Bool,
        dismissedTargetsSignature: String?,
        lastFailureMessage: String?
    ) -> ConfirmPromptContent {
        let selected = targets.first { canonical($0.path) == canonical(selectedPath) } ?? targets.first
        let selectedPath = selected?.path ?? ""
        let selectedFolderName = selected?.folderName ?? ""
        func hidden() -> ConfirmPromptContent {
            ConfirmPromptContent(
                visible: false,
                question: question,
                targetPath: selectedPath,
                targetFolderName: selectedFolderName,
                targets: targets,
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
                targetPath: selectedPath,
                targetFolderName: selectedFolderName,
                targets: targets,
                statusText: status,
                canConfirm: canConfirm,
                canDismiss: canDismiss,
                isNavigating: navigating,
                panelFrameTopLeft: observation?.frame
            )
        }

        guard observation != nil, axTrusted, let selected else {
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
        if let dismissedTargetsSignature,
           dismissedTargetsSignature == candidatesSignature(for: targets.map(\.path)) {
            return hidden()
        }
        switch selected.state {
        case .empty:
            return visible(status: "目录为空，暂不支持跳转", canConfirm: false, canDismiss: true)
        case .alreadyAtTarget:
            return visible(status: "当前已在目标目录", canConfirm: false, canDismiss: true)
        case .ready:
            return visible(status: "", canConfirm: true, canDismiss: true)
        }
    }

    private static func canonical(_ path: String?) -> String? {
        path.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path }
    }
}
