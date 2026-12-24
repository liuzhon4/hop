import Foundation

public enum PanelClassifier {
    private static let fileContainerRoles: Set<String> = [
        "AXList", "AXOutline", "AXTable", "AXBrowser", "AXColumn", "AXRow"
    ]

    public static func classify(
        _ snapshot: PanelSnapshot,
        budget: SnapshotBudget = .default
    ) -> ClassificationEvidence {
        var uniqueNodes: [String: AXNodeSnapshot] = [:]
        for node in snapshot.windows + [snapshot.focusedWindow].compactMap({ $0 }) {
            uniqueNodes[node.id] = node
        }

        let candidates = uniqueNodes.values
            .filter { ($0.role == "AXWindow" || $0.role == "AXSheet") && $0.identifier != nil }
            .sorted { $0.id < $1.id }
        var visited = 0
        var truncated = snapshot.isTruncated
        var accepted: [(id: String, kind: PanelKind)] = []
        var sawSavePanel = false
        var sawOpenIdentifier = false

        for candidate in candidates {
            if candidate.identifier == "save-panel" {
                sawSavePanel = true
                continue
            }
            guard candidate.identifier == "open-panel" else { continue }
            sawOpenIdentifier = true
            let hasNativeActions = containsNativeActionPair(
                candidate,
                budget: budget,
                visited: &visited,
                truncated: &truncated
            )
            if hasNativeActions {
                accepted.append((candidate.id, .open))
            }
        }

        var reasons: [String] = []
        if accepted.count > 1 {
            reasons.append("ambiguous-open-panels")
        } else if truncated {
            reasons.append("snapshot-budget-exhausted")
        } else if accepted.isEmpty, sawOpenIdentifier {
            reasons.append("missing-native-action-pair")
        } else if accepted.isEmpty, sawSavePanel {
            reasons.append("save-panel-not-supported")
        } else if accepted.isEmpty {
            reasons.append("no-native-open-panel")
        }

        let acceptedPanel = accepted.count == 1 && !truncated ? accepted[0] : nil
        return ClassificationEvidence(
            kind: acceptedPanel?.kind,
            panelID: acceptedPanel?.id,
            canNavigate: acceptedPanel != nil,
            rejectionReasons: reasons,
            isTruncated: truncated,
            visitedNodeCount: visited
        )
    }

    private static func containsNativeActionPair(
        _ root: AXNodeSnapshot,
        budget: SnapshotBudget,
        visited: inout Int,
        truncated: inout Bool
    ) -> Bool {
        var queue: [(node: AXNodeSnapshot, depth: Int)] = [(root, 0)]
        var foundCancel = false
        var foundOpen = false

        while !queue.isEmpty {
            if visited >= budget.maximumNodes {
                truncated = true
                return false
            }
            let (node, depth) = queue.removeFirst()
            visited += 1

            if node.role == "AXButton" {
                if node.identifier == "CancelButton" || ["Cancel", "取消"].contains(node.title) {
                    foundCancel = true
                }
                if node.identifier == "OKButton" || ["Open", "打开"].contains(node.title) {
                    foundOpen = true
                }
                if foundCancel && foundOpen { return true }
            }

            if let role = node.role, fileContainerRoles.contains(role) { continue }
            if node.children.isEmpty { continue }
            if depth >= budget.maximumDepth {
                truncated = true
                continue
            }
            queue.append(contentsOf: node.children.map { ($0, depth + 1) })
        }
        return false
    }
}
