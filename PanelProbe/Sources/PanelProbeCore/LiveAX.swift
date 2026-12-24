import ApplicationServices
import Foundation

public enum AXSnapshotError: Error, Equatable {
    case invalidAttribute(expected: String, actual: String)
    case readFailed(attribute: String, code: Int32)
}

public enum LiveAXDecoder {
    public static func optionalString(_ value: Any?) throws -> String? {
        guard let value, !(value is NSNull) else { return nil }
        guard let string = value as? String else {
            throw AXSnapshotError.invalidAttribute(
                expected: "String",
                actual: String(describing: type(of: value))
            )
        }
        return string
    }
}

public struct SnapshotTraversalTracker {
    private let maximumNodes: Int
    public private(set) var visitedNodeCount = 0
    public private(set) var isTruncated = false

    public init(maximumNodes: Int) {
        self.maximumNodes = maximumNodes
    }

    public mutating func visitNode() -> Bool {
        guard visitedNodeCount < maximumNodes else {
            isTruncated = true
            return false
        }
        visitedNodeCount += 1
        return true
    }

    public mutating func markTruncated() {
        isTruncated = true
    }
}

public struct LiveAXSnapshotter {
    private let budget: SnapshotBudget

    public init(budget: SnapshotBudget = .default) {
        self.budget = budget
    }

    public func snapshot(processIdentifier: Int32, generation: Int = 1) throws -> PanelSnapshot {
        let application = AXUIElementCreateApplication(processIdentifier)
        let windowElements = try elements(application, attribute: kAXWindowsAttribute)
        let focusedElement = try element(application, attribute: kAXFocusedWindowAttribute)
        var tracker = SnapshotTraversalTracker(maximumNodes: budget.maximumNodes)
        var windows: [AXNodeSnapshot] = []
        for window in windowElements {
            windows.append(try snapshotNode(window, depth: 0, tracker: &tracker))
        }
        let focused = try focusedElement.map {
            try snapshotNode($0, depth: 0, tracker: &tracker)
        }
        return PanelSnapshot(
            processIdentifier: processIdentifier,
            generation: generation,
            windows: windows,
            focusedWindow: focused,
            isTruncated: tracker.isTruncated,
            visitedNodeCount: tracker.visitedNodeCount
        )
    }

    private func snapshotNode(
        _ element: AXUIElement,
        depth: Int,
        tracker: inout SnapshotTraversalTracker
    ) throws -> AXNodeSnapshot {
        guard tracker.visitNode() else {
            return AXNodeSnapshot(id: String(CFHash(element)))
        }
        let role = try string(element, attribute: kAXRoleAttribute)
        let identifier = try string(element, attribute: kAXIdentifierAttribute)
        let shouldReadChildren = depth > 0 || role == "AXSheet" || identifier == "open-panel" || identifier == "save-panel"
        var children: [AXNodeSnapshot] = []

        if shouldReadChildren,
           !(role.map(Self.fileContainerRoles.contains) ?? false) {
            guard depth < budget.maximumDepth else {
                tracker.markTruncated()
                return AXNodeSnapshot(
                    id: String(CFHash(element)),
                    role: role,
                    subrole: try string(element, attribute: kAXSubroleAttribute),
                    identifier: identifier,
                    title: try string(element, attribute: kAXTitleAttribute)
                )
            }
            for rawChild in try rawValues(element, attribute: kAXChildrenAttribute) {
                guard tracker.visitedNodeCount < budget.maximumNodes else {
                    tracker.markTruncated()
                    break
                }
                let child = try decodeElement(rawChild)
                children.append(try snapshotNode(child, depth: depth + 1, tracker: &tracker))
            }
        }

        return AXNodeSnapshot(
            id: String(CFHash(element)),
            role: role,
            subrole: try string(element, attribute: kAXSubroleAttribute),
            identifier: identifier,
            title: try string(element, attribute: kAXTitleAttribute),
            children: children
        )
    }

    private func string(_ element: AXUIElement, attribute: String) throws -> String? {
        try LiveAXDecoder.optionalString(try value(element, attribute: attribute))
    }

    private func element(_ element: AXUIElement, attribute: String) throws -> AXUIElement? {
        guard let value = try value(element, attribute: attribute) else { return nil }
        return try decodeElement(value)
    }

    private func elements(_ element: AXUIElement, attribute: String) throws -> [AXUIElement] {
        try rawValues(element, attribute: attribute).map(decodeElement)
    }

    private func rawValues(_ element: AXUIElement, attribute: String) throws -> [Any] {
        guard let value = try value(element, attribute: attribute) else { return [] }
        guard let rawValues = value as? [Any] else {
            throw AXSnapshotError.invalidAttribute(
                expected: "Array",
                actual: String(describing: type(of: value))
            )
        }
        return rawValues
    }

    private func decodeElement(_ value: Any) throws -> AXUIElement {
        let cfValue = value as CFTypeRef
        guard CFGetTypeID(cfValue) == AXUIElementGetTypeID() else {
            throw AXSnapshotError.invalidAttribute(
                expected: "AXUIElement",
                actual: String(describing: type(of: value))
            )
        }
        return cfValue as! AXUIElement
    }

    private func value(_ element: AXUIElement, attribute: String) throws -> Any? {
        var rawValue: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &rawValue)
        switch result {
        case .success:
            return rawValue
        case .noValue, .attributeUnsupported:
            return nil
        default:
            throw AXSnapshotError.readFailed(attribute: attribute, code: result.rawValue)
        }
    }

    private static let fileContainerRoles: Set<String> = [
        "AXList", "AXOutline", "AXTable", "AXBrowser", "AXColumn", "AXRow"
    ]
}
