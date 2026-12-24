import Foundation

public enum PanelKind: String, Codable, Equatable, Sendable {
    case open
    case save
}

public struct SnapshotBudget: Equatable, Sendable {
    public let maximumDepth: Int
    public let maximumNodes: Int

    public init(maximumDepth: Int, maximumNodes: Int) {
        self.maximumDepth = maximumDepth
        self.maximumNodes = maximumNodes
    }

    public static let `default` = SnapshotBudget(maximumDepth: 6, maximumNodes: 256)
}

public struct AXNodeSnapshot: Codable, Equatable, Sendable {
    public let id: String
    public let role: String?
    public let subrole: String?
    public let identifier: String?
    public let title: String?
    public let children: [AXNodeSnapshot]

    public init(
        id: String,
        role: String? = nil,
        subrole: String? = nil,
        identifier: String? = nil,
        title: String? = nil,
        children: [AXNodeSnapshot] = []
    ) {
        self.id = id
        self.role = role
        self.subrole = subrole
        self.identifier = identifier
        self.title = title
        self.children = children
    }
}

public struct PanelSnapshot: Codable, Equatable, Sendable {
    public let processIdentifier: Int32
    public let generation: Int
    public let windows: [AXNodeSnapshot]
    public let focusedWindow: AXNodeSnapshot?
    public let isTruncated: Bool
    public let visitedNodeCount: Int

    public init(
        processIdentifier: Int32,
        generation: Int,
        windows: [AXNodeSnapshot],
        focusedWindow: AXNodeSnapshot? = nil,
        isTruncated: Bool = false,
        visitedNodeCount: Int = 0
    ) {
        self.processIdentifier = processIdentifier
        self.generation = generation
        self.windows = windows
        self.focusedWindow = focusedWindow
        self.isTruncated = isTruncated
        self.visitedNodeCount = visitedNodeCount
    }
}

public struct ClassificationEvidence: Codable, Equatable, Sendable {
    public let kind: PanelKind?
    public let panelID: String?
    public let canNavigate: Bool
    public let rejectionReasons: [String]
    public let isTruncated: Bool
    public let visitedNodeCount: Int

    public init(
        kind: PanelKind?,
        panelID: String?,
        canNavigate: Bool,
        rejectionReasons: [String],
        isTruncated: Bool,
        visitedNodeCount: Int
    ) {
        self.kind = kind
        self.panelID = panelID
        self.canNavigate = canNavigate
        self.rejectionReasons = rejectionReasons
        self.isTruncated = isTruncated
        self.visitedNodeCount = visitedNodeCount
    }
}
