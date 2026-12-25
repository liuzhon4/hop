import Foundation
import PanelProbeCore

public struct DetectedPanelSnapshot: Codable {
    public let bundleIdentifier: String
    public let processIdentifier: Int32
    public let appName: String
    public let windowNumber: Int
    public let token: GenerationToken
    public let panelFrameTopLeft: [Double]
    public let directoryPath: String?
    public let rowCount: Int
    public let selectedRowCount: Int

    public init(observation: PanelObservation) {
        self.bundleIdentifier = observation.bundleIdentifier
        self.processIdentifier = observation.processIdentifier
        self.appName = observation.appName
        self.windowNumber = observation.windowNumber
        self.token = observation.token
        self.panelFrameTopLeft = [
            Double(observation.frame.origin.x),
            Double(observation.frame.origin.y),
            Double(observation.frame.width),
            Double(observation.frame.height)
        ]
        self.directoryPath = observation.directory.directoryPath
        self.rowCount = observation.directory.rowCount
        self.selectedRowCount = observation.directory.selectedRowCount
    }
}

public struct HelperStateSnapshot: Codable {
    public let timestamp: Double
    public let helperPID: Int32
    public let axTrusted: Bool
    public let screenCapturePreflight: Bool
    public let frontmostPID: Int32
    public let frontmostBundle: String?
    public let helperIsFrontmost: Bool
    public let folderPath: String?
    public let floatingVisible: Bool
    public let floatingFrameTopLeft: [Double]?
    public let locateButtonFrameTopLeft: [Double]?
    public let copyButtonFrameTopLeft: [Double]?
    public let statusText: String
    public let canLocate: Bool
    public let isNavigating: Bool
    public let detectedPanel: DetectedPanelSnapshot?
    public let lastOutcomeState: String?
    public let lastOutcomeReason: String?
    public let lastAction: String?
    public let autoLocateBundleIDs: [String]
    public let disabledBundleIDs: [String]
    public let stats: HelperStats
    public let folderSourceKind: String
    public let folderSourceDescription: String
    public let folderFallback: Bool
    public let loginItemEnabled: Bool
    public let onboardingShown: Bool
    public let promptVisible: Bool
    public let promptQuestion: String
    public let promptTargetPath: String?
    public let promptTargetFolderName: String?
    public let promptStatusText: String
    public let promptCanConfirm: Bool
    public let promptCanDismiss: Bool
    public let yesButtonFrameTopLeft: [Double]?
    public let noButtonFrameTopLeft: [Double]?
    public let promptTargetPaths: [String]?

    public init(
        timestamp: Double = Date().timeIntervalSince1970,
        helperPID: Int32,
        axTrusted: Bool,
        screenCapturePreflight: Bool,
        frontmostPID: Int32,
        frontmostBundle: String?,
        helperIsFrontmost: Bool,
        folderPath: String?,
        floatingVisible: Bool,
        floatingFrameTopLeft: [Double]?,
        locateButtonFrameTopLeft: [Double]?,
        copyButtonFrameTopLeft: [Double]?,
        statusText: String,
        canLocate: Bool,
        isNavigating: Bool,
        detectedPanel: DetectedPanelSnapshot?,
        lastOutcomeState: String?,
        lastOutcomeReason: String?,
        lastAction: String?,
        autoLocateBundleIDs: [String] = [],
        disabledBundleIDs: [String] = [],
        stats: HelperStats = HelperStats(),
        folderSourceKind: String = FolderSourceKind.manual.rawValue,
        folderSourceDescription: String = "手动目录",
        folderFallback: Bool = false,
        loginItemEnabled: Bool = false,
        onboardingShown: Bool = false,
        promptVisible: Bool = false,
        promptQuestion: String = "",
        promptTargetPath: String? = nil,
        promptTargetFolderName: String? = nil,
        promptStatusText: String = "",
        promptCanConfirm: Bool = false,
        promptCanDismiss: Bool = false,
        yesButtonFrameTopLeft: [Double]? = nil,
        noButtonFrameTopLeft: [Double]? = nil,
        promptTargetPaths: [String]? = nil
    ) {
        self.timestamp = timestamp
        self.helperPID = helperPID
        self.axTrusted = axTrusted
        self.screenCapturePreflight = screenCapturePreflight
        self.frontmostPID = frontmostPID
        self.frontmostBundle = frontmostBundle
        self.helperIsFrontmost = helperIsFrontmost
        self.folderPath = folderPath
        self.floatingVisible = floatingVisible
        self.floatingFrameTopLeft = floatingFrameTopLeft
        self.locateButtonFrameTopLeft = locateButtonFrameTopLeft
        self.copyButtonFrameTopLeft = copyButtonFrameTopLeft
        self.statusText = statusText
        self.canLocate = canLocate
        self.isNavigating = isNavigating
        self.detectedPanel = detectedPanel
        self.lastOutcomeState = lastOutcomeState
        self.lastOutcomeReason = lastOutcomeReason
        self.lastAction = lastAction
        self.autoLocateBundleIDs = autoLocateBundleIDs
        self.disabledBundleIDs = disabledBundleIDs
        self.stats = stats
        self.folderSourceKind = folderSourceKind
        self.folderSourceDescription = folderSourceDescription
        self.folderFallback = folderFallback
        self.loginItemEnabled = loginItemEnabled
        self.onboardingShown = onboardingShown
        self.promptVisible = promptVisible
        self.promptQuestion = promptQuestion
        self.promptTargetPath = promptTargetPath
        self.promptTargetFolderName = promptTargetFolderName
        self.promptStatusText = promptStatusText
        self.promptCanConfirm = promptCanConfirm
        self.promptCanDismiss = promptCanDismiss
        self.yesButtonFrameTopLeft = yesButtonFrameTopLeft
        self.noButtonFrameTopLeft = noButtonFrameTopLeft
        self.promptTargetPaths = promptTargetPaths
    }
}

public final class StateSnapshotWriter {
    public let fileURL: URL?

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else if let env = ProcessInfo.processInfo.environment["PANEL_HELPER_STATE_FILE"], !env.isEmpty {
            self.fileURL = URL(fileURLWithPath: env)
        } else {
            self.fileURL = nil
        }
    }

    public func write(_ snapshot: HelperStateSnapshot) {
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
