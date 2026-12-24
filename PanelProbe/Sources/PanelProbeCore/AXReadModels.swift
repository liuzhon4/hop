import Foundation

public struct AXReadNode {
    public let id: String
    public let role: String?
    public let subrole: String?
    public let identifier: String?
    public let title: String?
    public let value: String?
    public let children: [AXReadNode]

    public init(id: String = UUID().uuidString, role: String? = nil, subrole: String? = nil, identifier: String? = nil, title: String? = nil, value: String? = nil, children: [AXReadNode] = []) {
        self.id = id
        self.role = role
        self.subrole = subrole
        self.identifier = identifier
        self.title = title
        self.value = value
        self.children = children
    }

    var snapshot: AXNodeSnapshot {
        AXNodeSnapshot(id: id, role: role, subrole: subrole, identifier: identifier, title: title, children: children.map(\.snapshot))
    }
}

public enum AXReadError: Error {
    case notFound(String)
    case ambiguous(String)
    case invalidAttribute(String)
    case readFailed(String, Int32)
    case truncated(String)
}

public enum AXSheetOwnership {
    public static func belongs(
        candidate: AXElementIdentity,
        panel: AXElementIdentity,
        ancestors: [AXElementIdentity]
    ) -> Bool {
        guard let first = ancestors.first, first == candidate else { return false }
        return ancestors.dropFirst().contains(panel)
    }
}

public enum AXCandidateResolver {
    public static func singleOpenPanel(_ roots: [AXReadNode]) throws -> AXReadNode {
        let snapshot = PanelSnapshot(processIdentifier: 0, generation: 1, windows: roots.map(\.snapshot))
        let evidence = PanelClassifier.classify(snapshot)
        guard evidence.canNavigate, let panelID = evidence.panelID,
              let panel = roots.first(where: { $0.id == panelID }) else {
            throw AXReadError.notFound("unique native open panel")
        }
        return panel
    }

    public static func singleGoToSheet(_ root: AXReadNode) throws -> AXReadNode {
        let candidates = try bounded(root).filter {
            $0.role == "AXSheet" && $0.identifier == "GoToWindow"
        }
        guard candidates.count == 1 else {
            throw candidates.isEmpty
                ? AXReadError.notFound("GoToWindow")
                : AXReadError.ambiguous("multiple GoToWindow sheets")
        }
        return candidates[0]
    }

    public static func singlePathField(_ root: AXReadNode) throws -> AXReadNode {
        let candidates = try bounded(root).filter {
            $0.role == "AXTextField" && $0.identifier == "PathTextField"
        }
        guard candidates.count == 1 else {
            throw candidates.isEmpty
                ? AXReadError.notFound("PathTextField")
                : AXReadError.ambiguous("multiple PathTextField values")
        }
        return candidates[0]
    }

    public static func oracleNonce(
        _ root: AXReadNode,
        allowsMessageFallback: Bool = true
    ) throws -> String {
        let candidates = try bounded(root).filter {
            $0.identifier == "PanelHostOracleNonce"
        }
        if candidates.count == 1, let value = candidates[0].value, !value.isEmpty {
            return value
        }
        if candidates.count > 1 {
            throw AXReadError.ambiguous("multiple PanelHostOracleNonce values")
        }
        guard allowsMessageFallback else {
            throw AXReadError.notFound("PanelHostOracleNonce accessory; message fallback disabled")
        }
        let messages = try bounded(root).filter {
            $0.identifier == "_messageTextField"
        }
        guard messages.count == 1 else {
            throw AXReadError.ambiguous("multiple PanelHostOracleNonce messages")
        }
        guard let message = messages[0].value,
              message.hasPrefix("PanelHostOracleNonce: ") else {
            throw AXReadError.notFound("PanelHostOracleNonce accessory or message")
        }
        let nonce = String(message.dropFirst("PanelHostOracleNonce: ".count))
        guard !nonce.isEmpty else { throw AXReadError.notFound("empty PanelHostOracleNonce message") }
        return nonce
    }

    private static func bounded(_ root: AXReadNode) throws -> [AXReadNode] {
        var output: [AXReadNode] = []
        var queue: [(AXReadNode, Int)] = [(root, 0)]
        while !queue.isEmpty {
            if output.count >= SnapshotBudget.default.maximumNodes {
                throw AXReadError.truncated("AX candidate node budget")
            }
            let (node, depth) = queue.removeFirst()
            output.append(node)
            if let role = node.role,
               ["AXList", "AXOutline", "AXTable", "AXBrowser", "AXColumn", "AXRow"].contains(role) {
                continue
            }
            if depth >= SnapshotBudget.default.maximumDepth, !node.children.isEmpty {
                throw AXReadError.truncated("AX candidate depth budget")
            }
            queue.append(contentsOf: node.children.map { ($0, depth + 1) })
        }
        return output
    }
}
