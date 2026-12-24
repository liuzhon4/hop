import Foundation

public struct NavigationContext {
    public let expectedBundleID: String
    public var actualBundleID: String?
    public var isTrusted: Bool
    public var isFrontmost: Bool
    public var isSecureInput: Bool
    public var targetExists: Bool
    public var targetIsDirectory: Bool
    public let panelGeneration: Int
    public let currentGeneration: Int

    public init(
        expectedBundleID: String,
        actualBundleID: String?,
        isTrusted: Bool,
        isFrontmost: Bool,
        isSecureInput: Bool,
        targetExists: Bool,
        targetIsDirectory: Bool,
        panelGeneration: Int,
        currentGeneration: Int
    ) {
        self.expectedBundleID = expectedBundleID
        self.actualBundleID = actualBundleID
        self.isTrusted = isTrusted
        self.isFrontmost = isFrontmost
        self.isSecureInput = isSecureInput
        self.targetExists = targetExists
        self.targetIsDirectory = targetIsDirectory
        self.panelGeneration = panelGeneration
        self.currentGeneration = currentGeneration
    }
}

public enum NavigationTerminalState: String, Codable {
    case pending
    case succeeded
    case aborted
    case unverified
}

public enum NavigationMutation: Equatable {
    case sendGoToShortcut
    case writePath(String)
    case pressGo(buttonID: String)
    case confirmPath(fieldID: String)
}

public struct Navigator {
    private enum Phase {
        case idle
        case awaitingSheet
        case awaitingGoButton
        case awaitingVerification
        case finished
    }

    private var phase = Phase.idle
    private var expectedGeneration = 0
    private var expectedSheetID: String?
    private var targetPath = ""
    public private(set) var terminalState = NavigationTerminalState.pending

    public init() {}

    public mutating func begin(
        context: NavigationContext,
        targetPath: String
    ) throws -> NavigationMutation? {
        guard phase == .idle,
              context.isTrusted,
              context.actualBundleID == context.expectedBundleID,
              context.isFrontmost,
              !context.isSecureInput,
              context.targetExists,
              context.targetIsDirectory,
              context.panelGeneration == context.currentGeneration,
              !targetPath.isEmpty else {
            abort()
            return nil
        }
        self.targetPath = targetPath
        expectedGeneration = context.panelGeneration
        phase = .awaitingSheet
        return .sendGoToShortcut
    }

    public mutating func goToSheetReady(
        panelGeneration: Int,
        sheetID: String
    ) throws -> NavigationMutation? {
        guard phase == .awaitingSheet,
              panelGeneration == expectedGeneration,
              !sheetID.isEmpty else {
            abort()
            return nil
        }
        expectedSheetID = sheetID
        phase = .awaitingGoButton
        return .writePath(targetPath)
    }

    public mutating func goButtonReady(
        panelGeneration: Int,
        sheetID: String,
        buttonID: String
    ) throws -> NavigationMutation? {
        guard phase == .awaitingGoButton else {
            if phase == .awaitingVerification {
                terminalState = .unverified
                phase = .finished
            }
            return nil
        }
        guard panelGeneration == expectedGeneration,
              sheetID == expectedSheetID,
              !buttonID.isEmpty else {
            abort()
            return nil
        }
        phase = .awaitingVerification
        return .pressGo(buttonID: buttonID)
    }

    public mutating func pathFieldReadyForConfirmation(
        panelGeneration: Int,
        sheetID: String,
        fieldID: String,
        fieldIsFocused: Bool
    ) throws -> NavigationMutation? {
        guard phase == .awaitingGoButton else {
            if phase == .awaitingVerification {
                terminalState = .unverified
                phase = .finished
            }
            return nil
        }
        guard fieldIsFocused,
              panelGeneration == expectedGeneration,
              sheetID == expectedSheetID,
              !fieldID.isEmpty else {
            abort()
            return nil
        }
        phase = .awaitingVerification
        return .confirmPath(fieldID: fieldID)
    }

    public mutating func verify(
        directoryPath: String?,
        selectedPaths: [String],
        expectedPath: String
    ) {
        guard phase == .awaitingVerification else { return }
        if selectedPaths.isEmpty,
           let directoryPath,
           canonical(directoryPath) == canonical(expectedPath) {
            terminalState = .succeeded
        } else {
            terminalState = .unverified
        }
        phase = .finished
    }

    public mutating func abort() {
        guard phase != .finished else { return }
        terminalState = .aborted
        phase = .finished
    }

    private func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }
}
