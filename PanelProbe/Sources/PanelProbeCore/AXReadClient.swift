import ApplicationServices
import Foundation

public final class AXReadClient: AXReading {
    private let processIdentifier: Int32
    private let allowsMessageFallback: Bool
    public private(set) var isTruncated = false

    public init(processIdentifier: Int32, allowsMessageFallback: Bool = false) {
        self.processIdentifier = processIdentifier
        self.allowsMessageFallback = allowsMessageFallback
    }

    public func openPanels() throws -> [AXElementIdentity] {
        isTruncated = false
        var output: [AXElementIdentity] = []
        for identity in try topLevelElements() {
            let node = try readNode(identity.element, depth: 0, visited: 0)
            guard (try? AXCandidateResolver.singleOpenPanel([node])) != nil else { continue }
            if !output.contains(identity) { output.append(identity) }
        }
        return output
    }

    public func goToSheets(panel: AXElementIdentity) throws -> [AXElementIdentity] {
        var candidates = try elements(panel.element, attribute: "AXSheets")
        let application = AXUIElementCreateApplication(processIdentifier)
        if let focused = try element(application, attribute: kAXFocusedWindowAttribute),
           try string(focused, attribute: kAXRoleAttribute) == "AXSheet" {
            var ancestors = [AXElementIdentity(element: focused)]
            var current = focused
            for _ in 0..<8 {
                guard let parent = try element(current, attribute: kAXParentAttribute) else { break }
                ancestors.append(AXElementIdentity(element: parent))
                current = parent
            }
            if AXSheetOwnership.belongs(
                candidate: AXElementIdentity(element: focused),
                panel: panel,
                ancestors: ancestors
            ) {
                candidates.append(focused)
            }
        }
        candidates.append(contentsOf: try descendants(panel.element))
        var output: [AXElementIdentity] = []
        for candidate in candidates {
            guard try string(candidate, attribute: kAXRoleAttribute) == "AXSheet",
                  try string(candidate, attribute: kAXIdentifierAttribute) == "GoToWindow" else { continue }
            let identity = AXElementIdentity(element: candidate)
            if !output.contains(identity) { output.append(identity) }
        }
        return output
    }

    public func pathFields(sheet: AXElementIdentity) throws -> [AXElementIdentity] {
        var output: [AXElementIdentity] = []
        for candidate in try descendants(sheet.element) {
            guard try string(candidate, attribute: kAXRoleAttribute) == "AXTextField",
                  try string(candidate, attribute: kAXIdentifierAttribute) == "PathTextField" else { continue }
            let identity = AXElementIdentity(element: candidate)
            if !output.contains(identity) { output.append(identity) }
        }
        return output
    }

    public func oracleNonce(panel: AXElementIdentity) throws -> String {
        let candidates = try descendants(panel.element).filter {
            (try? string($0, attribute: kAXIdentifierAttribute)) == "PanelHostOracleNonce"
        }
        if candidates.count == 1 {
            guard let nonce = try string(candidates[0], attribute: kAXValueAttribute), !nonce.isEmpty else {
                throw AXReadError.notFound("PanelHostOracleNonce value")
            }
            return nonce
        }
        if candidates.count > 1 {
            throw AXReadError.ambiguous("multiple PanelHostOracleNonce accessories")
        }
        guard allowsMessageFallback else {
            throw AXReadError.notFound("PanelHostOracleNonce accessory; message fallback disabled")
        }
        let messages = try descendants(panel.element).filter {
            (try? string($0, attribute: kAXIdentifierAttribute)) == "_messageTextField"
        }
        guard messages.count == 1,
              let message = try string(messages[0], attribute: kAXValueAttribute),
              message.hasPrefix("PanelHostOracleNonce: ") else {
            throw AXReadError.notFound("PanelHostOracleNonce accessory or message")
        }
        return String(message.dropFirst("PanelHostOracleNonce: ".count))
    }

    public func stringValue(_ element: AXElementIdentity, attribute: String) throws -> String? {
        try string(element.element, attribute: attribute)
    }

    public func boolValue(_ element: AXElementIdentity, attribute: String) throws -> Bool? {
        guard let raw = try value(element.element, attribute: attribute) else { return nil }
        guard let number = raw as? NSNumber else {
            throw AXReadError.invalidAttribute(attribute)
        }
        return number.boolValue
    }

    public func documentPath(panel: AXElementIdentity) throws -> String? {
        guard let document = try string(panel.element, attribute: kAXDocumentAttribute) else { return nil }
        if document.hasPrefix("/") { return document }
        return URL(string: document)?.path
    }

    public func focusedElement() throws -> AXElementIdentity? {
        let application = AXUIElementCreateApplication(processIdentifier)
        guard let focused = try element(application, attribute: kAXFocusedUIElementAttribute) else { return nil }
        return AXElementIdentity(element: focused)
    }

    private func topLevelElements() throws -> [AXElementIdentity] {
        let application = AXUIElementCreateApplication(processIdentifier)
        let windows = try elements(application, attribute: kAXWindowsAttribute)
        let focused = try element(application, attribute: kAXFocusedWindowAttribute)
        return try Self.topLevelIdentities(
            windows: windows.map { AXElementIdentity(element: $0) },
            focusedWindow: focused.map { AXElementIdentity(element: $0) }
        ) { window in
            // Attached sheets are AXChildren of their host window, not AXWindows entries.
            // While another sheet (e.g. GoToWindow) is focused, the panel sheet is only
            // reachable this way.
            try elements(window.element, attribute: kAXChildrenAttribute)
                .filter { try string($0, attribute: kAXRoleAttribute) == "AXSheet" }
                .map { AXElementIdentity(element: $0) }
        }
    }

    static func topLevelIdentities(
        windows: [AXElementIdentity],
        focusedWindow: AXElementIdentity?,
        attachedSheets: (AXElementIdentity) throws -> [AXElementIdentity]
    ) rethrows -> [AXElementIdentity] {
        var output: [AXElementIdentity] = []
        func add(_ identity: AXElementIdentity) {
            if !output.contains(identity) { output.append(identity) }
        }
        for window in windows {
            add(window)
            for sheet in try attachedSheets(window) {
                add(sheet)
            }
        }
        if let focusedWindow {
            add(focusedWindow)
        }
        return output
    }

    private func readNode(_ element: AXUIElement, depth: Int, visited: Int) throws -> AXReadNode {
        let role = try string(element, attribute: kAXRoleAttribute)
        let identifier = try string(element, attribute: kAXIdentifierAttribute)
        var children: [AXReadNode] = []
        var visited = visited + 1
        let expands = depth > 0 || role == "AXSheet" || identifier == "open-panel" || identifier == "save-panel"
        if expands,
           !(role.map(Self.fileRoles.contains) ?? false) {
            if depth >= SnapshotBudget.default.maximumDepth {
                isTruncated = true
            } else {
                for child in try elements(element, attribute: kAXChildrenAttribute) {
                    guard visited < SnapshotBudget.default.maximumNodes else {
                        isTruncated = true
                        break
                    }
                    let childNode = try readNode(child, depth: depth + 1, visited: visited)
                    visited += Self.count(childNode)
                    children.append(childNode)
                }
            }
        }
        let value = ["PanelHostOracleNonce", "PathTextField", "_messageTextField"].contains(identifier)
            ? try string(element, attribute: kAXValueAttribute)
            : nil
        return AXReadNode(
            id: String(CFHash(element)),
            role: role,
            subrole: try string(element, attribute: kAXSubroleAttribute),
            identifier: identifier,
            title: try string(element, attribute: kAXTitleAttribute),
            value: value,
            children: children
        )
    }

    private func descendants(_ root: AXUIElement) throws -> [AXUIElement] {
        var output: [AXUIElement] = []
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        while !queue.isEmpty {
            if output.count >= SnapshotBudget.default.maximumNodes {
                throw AXReadError.truncated("AX descendant node budget")
            }
            let (element, depth) = queue.removeFirst()
            if element != root { output.append(element) }
            if let role = try string(element, attribute: kAXRoleAttribute), Self.fileRoles.contains(role) {
                continue
            }
            let children = try elements(element, attribute: kAXChildrenAttribute)
            if depth >= SnapshotBudget.default.maximumDepth, !children.isEmpty {
                throw AXReadError.truncated("AX descendant depth budget")
            }
            queue.append(contentsOf: children.map { ($0, depth + 1) })
        }
        return output
    }

    private func string(_ element: AXUIElement, attribute: String) throws -> String? {
        guard let raw = try value(element, attribute: attribute) else { return nil }
        guard let result = raw as? String else { throw AXReadError.invalidAttribute(attribute) }
        return result
    }

    private func element(_ element: AXUIElement, attribute: String) throws -> AXUIElement? {
        guard let raw = try value(element, attribute: attribute) else { return nil }
        return try decodeElement(raw)
    }

    private func elements(_ element: AXUIElement, attribute: String) throws -> [AXUIElement] {
        guard let raw = try value(element, attribute: attribute) else { return [] }
        guard let values = raw as? [Any] else { throw AXReadError.invalidAttribute(attribute) }
        return try values.map(decodeElement)
    }

    private func decodeElement(_ raw: Any) throws -> AXUIElement {
        let cfValue = raw as CFTypeRef
        guard CFGetTypeID(cfValue) == AXUIElementGetTypeID() else {
            throw AXReadError.invalidAttribute("AXUIElement")
        }
        return cfValue as! AXUIElement
    }

    private func value(_ element: AXUIElement, attribute: String) throws -> Any? {
        var raw: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &raw)
        switch result {
        case .success: return raw
        case .noValue, .attributeUnsupported: return nil
        default: throw AXReadError.readFailed(attribute, result.rawValue)
        }
    }

    private static func count(_ node: AXReadNode) -> Int {
        1 + node.children.reduce(0) { $0 + count($1) }
    }

    private static let fileRoles: Set<String> = [
        "AXList", "AXOutline", "AXTable", "AXBrowser", "AXColumn", "AXRow"
    ]
}

private func != (lhs: AXUIElement, rhs: AXUIElement) -> Bool {
    !CFEqual(lhs, rhs)
}
