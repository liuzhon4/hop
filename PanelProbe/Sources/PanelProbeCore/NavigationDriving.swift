import ApplicationServices
import Foundation

public struct NavigationHostContext {
    public let isTrusted: Bool
    public let frontmostProcessIdentifier: Int32?
    public let bundleIdentifier: String?
    public let isSecureInput: Bool

    public init(isTrusted: Bool, frontmostProcessIdentifier: Int32?, bundleIdentifier: String?, isSecureInput: Bool) {
        self.isTrusted = isTrusted
        self.frontmostProcessIdentifier = frontmostProcessIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.isSecureInput = isSecureInput
    }
}

public struct NavigationPanelEvidence<Element: Equatable> {
    public let element: Element
    public let axPanelNonce: String
    public let status: PanelHostStatus
    public let hasUniqueOpenPanel: Bool
    public let isTruncated: Bool
    public let hasStableGenerationToken: Bool
    public let targetExists: Bool
    public let targetIsDirectory: Bool

    public init(element: Element, axPanelNonce: String, status: PanelHostStatus, hasUniqueOpenPanel: Bool, isTruncated: Bool, hasStableGenerationToken: Bool, targetExists: Bool, targetIsDirectory: Bool) {
        self.element = element
        self.axPanelNonce = axPanelNonce
        self.status = status
        self.hasUniqueOpenPanel = hasUniqueOpenPanel
        self.isTruncated = isTruncated
        self.hasStableGenerationToken = hasStableGenerationToken
        self.targetExists = targetExists
        self.targetIsDirectory = targetIsDirectory
    }
}

public struct NavigationGoSheetEvidence<Element: Equatable> {
    public let panel: Element
    public let sheet: Element
    public let field: Element
    public let isGoToWindow: Bool
    public let hasUniquePathField: Bool
    public let hasUniqueGoToWindow: Bool

    public init(panel: Element, sheet: Element, field: Element, isGoToWindow: Bool, hasUniquePathField: Bool, hasUniqueGoToWindow: Bool) {
        self.panel = panel
        self.sheet = sheet
        self.field = field
        self.isGoToWindow = isGoToWindow
        self.hasUniquePathField = hasUniquePathField
        self.hasUniqueGoToWindow = hasUniqueGoToWindow
    }
}

public struct NavigationVerification<Element: Equatable> {
    public let panel: Element?
    public let goSheetConfirmedAbsent: Bool
    public let status: PanelHostStatus?
    public let directoryPath: String?
    public let selectedPaths: [String]
    public let frontmostMatches: Bool

    public init(panel: Element?, goSheetConfirmedAbsent: Bool, status: PanelHostStatus?, directoryPath: String?, selectedPaths: [String], frontmostMatches: Bool) {
        self.panel = panel
        self.goSheetConfirmedAbsent = goSheetConfirmedAbsent
        self.status = status
        self.directoryPath = directoryPath
        self.selectedPaths = selectedPaths
        self.frontmostMatches = frontmostMatches
    }
}

public struct NavigationReturnEvents {
    public let id: UUID
    public init() { self.id = UUID() }
}

public struct AXElementIdentity: Equatable {
    public let element: AXUIElement
    public init(element: AXUIElement) { self.element = element }
    public static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.element, rhs.element) }
}

public protocol NavigationDriving: AnyObject {
    associatedtype Element: Equatable
    func nowUptime() -> Double
    func hostContext() -> NavigationHostContext
    func panel() throws -> NavigationPanelEvidence<Element>
    func sendGoToShortcut() throws
    func goToSheet(panel: Element) throws -> NavigationGoSheetEvidence<Element>
    func writePath(_ path: String, to field: Element) throws
    func readPath(field: Element) throws -> String
    func focus(field: Element) throws
    func isFocused(field: Element) throws -> Bool
    func makeReturnEvents() throws -> NavigationReturnEvents
    func postReturnDown(_ events: NavigationReturnEvents) throws
    func postReturnUp(_ events: NavigationReturnEvents) throws
    func verification(panel: Element, sheet: Element, token: GenerationToken, previousWriteSequence: UInt64) throws -> NavigationVerification<Element>
}

public struct NavigationRequest {
    public let expectedProcessIdentifier: Int32
    public let expectedBundleID: String
    public let targetPath: String
    public let workingDirectory: URL

    public init(expectedProcessIdentifier: Int32, expectedBundleID: String, targetPath: String, workingDirectory: URL) {
        self.expectedProcessIdentifier = expectedProcessIdentifier
        self.expectedBundleID = expectedBundleID
        self.targetPath = targetPath
        self.workingDirectory = workingDirectory
    }
}

public enum NavigationOutcomeState: String, Codable {
    case succeeded
    case alreadyAtTarget
    case aborted
    case unverified
}

public enum NavigationOutcomeCode: String, Codable {
    case unspecified
    case stageBoundary
    case failure
}

public struct NavigationOutcome: Codable {
    public let state: NavigationOutcomeState
    public let reason: String
    public let code: NavigationOutcomeCode
    public let goToPostCount: Int
    public let returnDownPostCount: Int
    public let returnUpPostCount: Int
    public let goToAttemptCount: Int
    public let returnDownAttemptCount: Int
    public let returnUpAttemptCount: Int

    public init(state: NavigationOutcomeState, reason: String, goToPostCount: Int, returnDownPostCount: Int, returnUpPostCount: Int, goToAttemptCount: Int = 0, returnDownAttemptCount: Int = 0, returnUpAttemptCount: Int = 0, code: NavigationOutcomeCode = .unspecified) {
        self.state = state
        self.reason = reason
        self.code = code
        self.goToPostCount = goToPostCount
        self.returnDownPostCount = returnDownPostCount
        self.returnUpPostCount = returnUpPostCount
        self.goToAttemptCount = goToAttemptCount
        self.returnDownAttemptCount = returnDownAttemptCount
        self.returnUpAttemptCount = returnUpAttemptCount
    }
}

public enum NavigationError: Error {
    case realEventsDisabled
    case invalidEvidence(String)
}
