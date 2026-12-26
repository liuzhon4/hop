import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Darwin
import Foundation

public enum BootSession {
    public static func uuid() throws -> String {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else {
            throw NavigationError.invalidEvidence("boot session UUID unavailable")
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else {
            throw NavigationError.invalidEvidence("boot session UUID unavailable")
        }
        let value = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw NavigationError.invalidEvidence("boot session UUID unavailable") }
        return value
    }
}

public enum ExternalPanelToken {
    public static func make(
        bundleIdentifier: String,
        processIdentifier: Int32,
        windowNumber: Int,
        bootSessionUUID: String
    ) -> GenerationToken {
        GenerationToken(
            hostInstanceID: "external:\(bundleIdentifier):\(bootSessionUUID)",
            processIdentifier: processIdentifier,
            generation: windowNumber,
            panelNonce: "external-window:\(bundleIdentifier):\(processIdentifier):\(windowNumber):\(bootSessionUUID)"
        )
    }
}

public struct ExternalDirectoryEvidence: Codable, Equatable {
    public let itemURLs: [String]
    public let directoryPath: String?
    public let selectedItemURLs: [String]
    public let selectedRowCount: Int
    public let rowCount: Int
    public let listViewPresent: Bool
    public let wherePopupValue: String?
    public let isConsistent: Bool

    public init(
        itemURLs: [String],
        directoryPath: String?,
        selectedItemURLs: [String],
        selectedRowCount: Int,
        rowCount: Int,
        listViewPresent: Bool,
        wherePopupValue: String?,
        isConsistent: Bool
    ) {
        self.itemURLs = itemURLs
        self.directoryPath = directoryPath
        self.selectedItemURLs = selectedItemURLs
        self.selectedRowCount = selectedRowCount
        self.rowCount = rowCount
        self.listViewPresent = listViewPresent
        self.wherePopupValue = wherePopupValue
        self.isConsistent = isConsistent
    }

    public static func derive(
        itemURLs: [String],
        selectedItemURLs: [String],
        selectedRowCount: Int,
        rowCount: Int,
        listViewPresent: Bool,
        wherePopupValue: String?
    ) -> ExternalDirectoryEvidence {
        let canonicalURLs = itemURLs.map {
            URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path
        }
        let parents = Set(canonicalURLs.map { URL(fileURLWithPath: $0).deletingLastPathComponent().path })
        let consistent = canonicalURLs.isEmpty || parents.count == 1
        let directoryPath = parents.count == 1 ? parents.first : nil
        return ExternalDirectoryEvidence(
            itemURLs: canonicalURLs,
            directoryPath: directoryPath,
            selectedItemURLs: selectedItemURLs,
            selectedRowCount: selectedRowCount,
            rowCount: rowCount,
            listViewPresent: listViewPresent,
            wherePopupValue: wherePopupValue,
            isConsistent: consistent
        )
    }
}

public protocol ExternalAXReading: AnyObject {
    var isTruncated: Bool { get }
    func openPanels() throws -> [AXElementIdentity]
    func goToSheets(panel: AXElementIdentity) throws -> [AXElementIdentity]
    func pathFields(sheet: AXElementIdentity) throws -> [AXElementIdentity]
    func stringValue(_ element: AXElementIdentity, attribute: String) throws -> String?
    func boolValue(_ element: AXElementIdentity, attribute: String) throws -> Bool?
    func focusedElement() throws -> AXElementIdentity?
    func directoryEvidence(panel: AXElementIdentity) throws -> ExternalDirectoryEvidence
    func windowNumber(panel: AXElementIdentity) throws -> Int
}

public final class ExternalAXReadClient: ExternalAXReading {
    private let processIdentifier: Int32
    private let core: AXReadClient

    public var isTruncated: Bool { core.isTruncated }

    public init(processIdentifier: Int32) {
        self.processIdentifier = processIdentifier
        self.core = AXReadClient(processIdentifier: processIdentifier, allowsMessageFallback: false)
    }

    public func openPanels() throws -> [AXElementIdentity] { try core.openPanels() }
    public func goToSheets(panel: AXElementIdentity) throws -> [AXElementIdentity] { try core.goToSheets(panel: panel) }
    public func pathFields(sheet: AXElementIdentity) throws -> [AXElementIdentity] { try core.pathFields(sheet: sheet) }
    public func stringValue(_ element: AXElementIdentity, attribute: String) throws -> String? {
        try core.stringValue(element, attribute: attribute)
    }
    public func boolValue(_ element: AXElementIdentity, attribute: String) throws -> Bool? {
        try core.boolValue(element, attribute: attribute)
    }
    public func focusedElement() throws -> AXElementIdentity? { try core.focusedElement() }

    public func directoryEvidence(panel: AXElementIdentity) throws -> ExternalDirectoryEvidence {
        let wherePopup = try findElement(under: panel.element, identifier: "where popup")
        let whereValue = try wherePopup.flatMap { try stringValue($0, attribute: kAXValueAttribute) }
        guard let outline = try findElement(under: panel.element, identifier: "ListView"),
              try role(outline) == "AXOutline" else {
            return ExternalDirectoryEvidence.derive(
                itemURLs: [], selectedItemURLs: [], selectedRowCount: 0, rowCount: 0,
                listViewPresent: false, wherePopupValue: whereValue
            )
        }
        let rows = try elements(outline, attribute: "AXRows")
        let selectedRows = try elements(outline, attribute: "AXSelectedRows")
        var itemURLs: [String] = []
        var selectedItemURLs: [String] = []
        var selectedRowCount = 0
        for row in rows.prefix(30) {
            let isSelected = try boolValue(row, attribute: kAXSelectedAttribute) == true
                || selectedRows.contains { CFEqual($0, row) }
            if isSelected { selectedRowCount += 1 }
            if let rawURL = try rowURL(row) {
                let resolved = URL(string: rawURL).map { $0.standardizedFileURL.resolvingSymlinksInPath().path } ?? rawURL
                itemURLs.append(resolved)
                if isSelected { selectedItemURLs.append(resolved) }
            } else if isSelected {
                selectedItemURLs.append("<unresolved>")
            }
        }
        return ExternalDirectoryEvidence.derive(
            itemURLs: itemURLs,
            selectedItemURLs: selectedItemURLs,
            selectedRowCount: selectedRowCount,
            rowCount: rows.count,
            listViewPresent: true,
            wherePopupValue: whereValue
        )
    }

    public func windowNumber(panel: AXElementIdentity) throws -> Int {
        guard let position = try pointValue(panel.element, attribute: kAXPositionAttribute),
              let size = try sizeValue(panel.element, attribute: kAXSizeAttribute) else {
            throw AXReadError.notFound("panel frame")
        }
        let target = CGRect(origin: position, size: size)
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            throw AXReadError.notFound("CGWindow list")
        }
        var matches: [Int] = []
        for entry in list {
            guard let owner = entry[kCGWindowOwnerPID as String] as? Int32, owner == processIdentifier else { continue }
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let bounds = entry[kCGWindowBounds as String] as? [String: NSNumber],
                  let number = entry[kCGWindowNumber as String] as? Int else { continue }
            let rect = CGRect(
                x: bounds["X"]?.doubleValue ?? .nan,
                y: bounds["Y"]?.doubleValue ?? .nan,
                width: bounds["Width"]?.doubleValue ?? .nan,
                height: bounds["Height"]?.doubleValue ?? .nan
            )
            if abs(rect.origin.x - target.origin.x) <= 2,
               abs(rect.origin.y - target.origin.y) <= 2,
               abs(rect.width - target.width) <= 2,
               abs(rect.height - target.height) <= 2 {
                matches.append(number)
            }
        }
        guard matches.count == 1, let number = matches.first else {
            throw AXReadError.ambiguous("CGWindow match count \(matches.count)")
        }
        return number
    }

    private func rowURL(_ row: AXUIElement) throws -> String? {
        var queue: [(AXUIElement, Int)] = [(row, 0)]
        var visited = 0
        while !queue.isEmpty && visited < 60 {
            let (element, depth) = queue.removeFirst()
            visited += 1
            if depth > 0, let url = try urlString(element, attribute: "AXURL"), !url.isEmpty {
                return url
            }
            guard depth < 4 else { continue }
            var children = try elements(element, attribute: kAXChildrenAttribute)
            if children.isEmpty {
                children = try elements(element, attribute: "AXVisibleChildren")
            }
            for child in children {
                queue.append((child, depth + 1))
            }
        }
        return nil
    }

    private func findElement(under root: AXUIElement, identifier: String) throws -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var visited = 0
        while !queue.isEmpty && visited < 250 {
            let (element, depth) = queue.removeFirst()
            visited += 1
            if depth > 0, try stringValue(element, attribute: kAXIdentifierAttribute) == identifier {
                return element
            }
            if depth >= 8 { continue }
            let role = try role(element)
            if let role, Self.fileRoles.contains(role) { continue }
            for child in try elements(element, attribute: kAXChildrenAttribute) {
                queue.append((child, depth + 1))
            }
        }
        return nil
    }

    private func role(_ element: AXUIElement) throws -> String? {
        try stringValue(element, attribute: kAXRoleAttribute)
    }

    private func stringValue(_ element: AXUIElement, attribute: String) throws -> String? {
        guard let raw = try value(element, attribute: attribute) else { return nil }
        return raw as? String
    }

    private func urlString(_ element: AXUIElement, attribute: String) throws -> String? {
        guard let raw = try value(element, attribute: attribute) else { return nil }
        if let string = raw as? String { return string }
        if let url = raw as? NSURL { return url.absoluteString }
        if let url = raw as? URL { return url.absoluteString }
        return nil
    }

    private func boolValue(_ element: AXUIElement, attribute: String) throws -> Bool? {
        (try value(element, attribute: attribute) as? NSNumber)?.boolValue
    }

    private func elements(_ element: AXUIElement, attribute: String) throws -> [AXUIElement] {
        guard let raw = try value(element, attribute: attribute) else { return [] }
        guard let values = raw as? [Any] else { throw AXReadError.invalidAttribute(attribute) }
        return try values.map { value in
            let cf = value as CFTypeRef
            guard CFGetTypeID(cf) == AXUIElementGetTypeID() else { throw AXReadError.invalidAttribute("AXUIElement") }
            return cf as! AXUIElement
        }
    }

    private func pointValue(_ element: AXUIElement, attribute: String) throws -> CGPoint? {
        guard let raw = try value(element, attribute: attribute) else { return nil }
        let cf = raw as CFTypeRef
        guard CFGetTypeID(cf) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(cf as! AXValue, .cgPoint, &point) ? point : nil
    }

    private func sizeValue(_ element: AXUIElement, attribute: String) throws -> CGSize? {
        guard let raw = try value(element, attribute: attribute) else { return nil }
        let cf = raw as CFTypeRef
        guard CFGetTypeID(cf) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(cf as! AXValue, .cgSize, &size) ? size : nil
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

    private static let fileRoles: Set<String> = [
        "AXList", "AXOutline", "AXTable", "AXBrowser", "AXColumn", "AXRow"
    ]
}

public struct ExternalPanelEvidence {
    public let element: AXElementIdentity
    public let bundleIdentifier: String
    public let processIdentifier: Int32
    public let token: GenerationToken
    public let windowNumber: Int
    public let bootSessionUUID: String
    public let directory: ExternalDirectoryEvidence
    public let hasUniqueOpenPanel: Bool
    public let isTruncated: Bool
    public let targetExists: Bool
    public let targetIsDirectory: Bool
}

public struct ExternalVerification<Element: Equatable> {
    public let panel: Element?
    public let goSheetConfirmedAbsent: Bool
    public let directory: ExternalDirectoryEvidence?
    public let frontmostMatches: Bool
}

public protocol ExternalNavigationDriving: AnyObject {
    func nowUptime() -> Double
    func hostContext() -> NavigationHostContext
    func panel() throws -> ExternalPanelEvidence
    func panelIdentity() throws -> ExternalPanelEvidence
    func sendGoToShortcut() throws
    func goToSheet(panel: AXElementIdentity) throws -> NavigationGoSheetEvidence<AXElementIdentity>
    func writePath(_ path: String, to field: AXElementIdentity) throws
    func readPath(field: AXElementIdentity) throws -> String
    func focus(field: AXElementIdentity) throws
    func isFocused(field: AXElementIdentity) throws -> Bool
    func makeReturnEvents() throws -> NavigationReturnEvents
    func postReturnDown(_ events: NavigationReturnEvents) throws
    func postReturnUp(_ events: NavigationReturnEvents) throws
    func verification(panel: AXElementIdentity, token: GenerationToken, previousDirectory: String?) throws -> ExternalVerification<AXElementIdentity>
}

extension ExternalNavigationDriving {
    public func panelIdentity() throws -> ExternalPanelEvidence {
        try panel()
    }
}

public final class SystemExternalNavigationDriver: ExternalNavigationDriving {

    private let processIdentifier: Int32
    private let reader: ExternalAXReading
    private let targetPath: String
    private let mutationClient: AXMutationClient?
    private let eventBackend: CGEventBackend?
    private let authorization: ExperimentAuthorization?
    private let hostContextProvider: (() -> NavigationHostContext)?

    public init(
        processIdentifier: Int32,
        reader: ExternalAXReading,
        targetPath: String,
        mutationClient: AXMutationClient? = nil,
        eventBackend: CGEventBackend? = nil,
        authorization: ExperimentAuthorization? = nil,
        hostContextProvider: (() -> NavigationHostContext)? = nil
    ) {
        self.processIdentifier = processIdentifier
        self.reader = reader
        self.targetPath = targetPath
        self.mutationClient = mutationClient
        self.eventBackend = eventBackend
        self.authorization = authorization
        self.hostContextProvider = hostContextProvider
    }

    public func nowUptime() -> Double { ProcessInfo.processInfo.systemUptime }

    public func hostContext() -> NavigationHostContext {
        if let hostContextProvider { return hostContextProvider() }
        RunLoop.current.run(mode: .default, before: Date())
        let bundleIdentifier = NSRunningApplication(processIdentifier: processIdentifier)?.bundleIdentifier
        return NavigationHostContext(
            isTrusted: bundleIdentifier.map { AccessibilityPermission.isTrusted(for: [$0]) } ?? AXIsProcessTrusted(),
            frontmostProcessIdentifier: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            bundleIdentifier: bundleIdentifier,
            isSecureInput: IsSecureEventInputEnabled()
        )
    }

    public func panel() throws -> ExternalPanelEvidence {
        try panelEvidence(includeDirectory: true)
    }

    public func panelIdentity() throws -> ExternalPanelEvidence {
        try panelEvidence(includeDirectory: false)
    }

    private func panelEvidence(includeDirectory: Bool) throws -> ExternalPanelEvidence {
        guard let bundleIdentifier = hostContext().bundleIdentifier,
              !bundleIdentifier.isEmpty else {
            throw NavigationError.invalidEvidence("external app bundle unavailable")
        }
        let panels = try reader.openPanels()
        guard panels.count == 1, !reader.isTruncated else {
            throw NavigationError.invalidEvidence("open panel is missing, ambiguous, or truncated")
        }
        let element = panels[0]
        // Directory evidence walks the file list and is expensive on out-of-process
        // Electron panels; heavy identity revalidations use panelIdentity() instead.
        let directory: ExternalDirectoryEvidence
        if includeDirectory {
            directory = try reader.directoryEvidence(panel: element)
        } else {
            directory = ExternalDirectoryEvidence.derive(
                itemURLs: [], selectedItemURLs: [], selectedRowCount: 0, rowCount: 0,
                listViewPresent: false, wherePopupValue: nil
            )
        }
        let windowNumber = try reader.windowNumber(panel: element)
        let bootUUID = try BootSession.uuid()
        let token = ExternalPanelToken.make(
            bundleIdentifier: bundleIdentifier,
            processIdentifier: processIdentifier,
            windowNumber: windowNumber,
            bootSessionUUID: bootUUID
        )
        var isDirectory = ObjCBool(false)
        let exists = FileManager.default.fileExists(atPath: targetPath, isDirectory: &isDirectory)
        return ExternalPanelEvidence(
            element: element,
            bundleIdentifier: bundleIdentifier,
            processIdentifier: processIdentifier,
            token: token,
            windowNumber: windowNumber,
            bootSessionUUID: bootUUID,
            directory: directory,
            hasUniqueOpenPanel: true,
            isTruncated: false,
            targetExists: exists,
            targetIsDirectory: isDirectory.boolValue
        )
    }

    public func goToSheet(panel: AXElementIdentity) throws -> NavigationGoSheetEvidence<AXElementIdentity> {
        let deadline = Date().addingTimeInterval(1.5)
        while true {
            let sheets = try reader.goToSheets(panel: panel)
            guard sheets.count <= 1 else {
                throw NavigationError.invalidEvidence("GoToWindow is ambiguous")
            }
            if sheets.count == 1 {
                let fields = try reader.pathFields(sheet: sheets[0])
                guard fields.count <= 1 else {
                    throw NavigationError.invalidEvidence("PathTextField is ambiguous")
                }
                if fields.count == 1 {
                    return NavigationGoSheetEvidence(
                        panel: panel,
                        sheet: sheets[0],
                        field: fields[0],
                        isGoToWindow: true,
                        hasUniquePathField: true,
                        hasUniqueGoToWindow: true
                    )
                }
            }
            if Date() >= deadline { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw NavigationError.invalidEvidence("GoToWindow is missing or ambiguous")
    }

    public func readPath(field: AXElementIdentity) throws -> String {
        guard let path = try reader.stringValue(field, attribute: kAXValueAttribute) else {
            throw NavigationError.invalidEvidence("path field has no string value")
        }
        return path
    }

    public func isFocused(field: AXElementIdentity) throws -> Bool {
        let flag = try reader.boolValue(field, attribute: kAXFocusedAttribute) ?? false
        let focused = try reader.focusedElement()
        return flag && focused == field
    }

    public func verification(
        panel: AXElementIdentity,
        token: GenerationToken,
        previousDirectory: String?
    ) throws -> ExternalVerification<AXElementIdentity> {
        let deadline = Date().addingTimeInterval(1.5)
        var latestDirectory: ExternalDirectoryEvidence?
        while true {
            do {
                let panels = try reader.openPanels()
                guard panels.count == 1, !reader.isTruncated, panels[0] == panel else {
                    throw NavigationError.invalidEvidence("verification panel is replaced, missing, or truncated")
                }
                let liveWindowNumber = try reader.windowNumber(panel: panels[0])
                let bootUUID = try BootSession.uuid()
                guard let bundle = hostContext().bundleIdentifier else {
                    throw NavigationError.invalidEvidence("verification app bundle unavailable")
                }
                let liveToken = ExternalPanelToken.make(
                    bundleIdentifier: bundle,
                    processIdentifier: processIdentifier,
                    windowNumber: liveWindowNumber,
                    bootSessionUUID: bootUUID
                )
                guard liveToken == token else {
                    throw NavigationError.invalidEvidence("external panel token changed during verification")
                }
                if try reader.goToSheets(panel: panels[0]).isEmpty {
                    Thread.sleep(forTimeInterval: 0.05)
                    if try reader.goToSheets(panel: panels[0]).isEmpty {
                        let directory = try reader.directoryEvidence(panel: panels[0])
                        latestDirectory = directory
                        let frontmost = hostContext().frontmostProcessIdentifier == processIdentifier
                        if frontmost,
                           directory.selectedRowCount == 0,
                           let directoryPath = directory.directoryPath,
                           canonical(directoryPath) == canonical(targetPath) {
                            let latestPanels = try reader.openPanels()
                            guard latestPanels.count == 1,
                                  !reader.isTruncated,
                                  latestPanels[0] == panels[0],
                                  try reader.windowNumber(panel: latestPanels[0]) == liveWindowNumber else {
                                throw NavigationError.invalidEvidence("external panel changed during verification")
                            }
                            return ExternalVerification(
                                panel: latestPanels[0],
                                goSheetConfirmedAbsent: true,
                                directory: directory,
                                frontmostMatches: true
                            )
                        }
                    }
                }
            } catch is AXReadError {
                // Transient AX invalidation while the sheet dismisses is inconclusive, never success.
            }
            if Date() >= deadline { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        let directory = try? reader.directoryEvidence(panel: panel)
        return ExternalVerification(
            panel: panel,
            goSheetConfirmedAbsent: false,
            directory: directory,
            frontmostMatches: hostContext().frontmostProcessIdentifier == processIdentifier
        )
    }

    private func canonical(_ path: String?) -> String? {
        path.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path }
    }

    public func sendGoToShortcut() throws {
        guard let eventBackend else { throw NavigationError.realEventsDisabled }
        try eventBackend.sendGoToShortcut(authorization: authorization)
    }
    public func writePath(_ path: String, to field: AXElementIdentity) throws {
        guard let mutationClient else { throw NavigationError.realEventsDisabled }
        try mutationClient.writePath(path, to: field, authorization: authorization)
    }
    public func focus(field: AXElementIdentity) throws {
        guard let mutationClient else { throw NavigationError.realEventsDisabled }
        try mutationClient.focus(field: field, authorization: authorization)
    }
    public func makeReturnEvents() throws -> NavigationReturnEvents {
        guard let eventBackend else { throw NavigationError.realEventsDisabled }
        return try eventBackend.makeReturnEvents(authorization: authorization)
    }
    public func postReturnDown(_ events: NavigationReturnEvents) throws {
        guard let eventBackend else { throw NavigationError.realEventsDisabled }
        try eventBackend.postReturnDown(events, authorization: authorization)
    }
    public func postReturnUp(_ events: NavigationReturnEvents) throws {
        guard let eventBackend else { throw NavigationError.realEventsDisabled }
        try eventBackend.postReturnUp(events, authorization: authorization)
    }
}

public final class ExternalNavigationSession {
    private let driver: ExternalNavigationDriving
    private let request: NavigationRequest
    private let safetyStoreDirectory: URL
    private let authorizedToken: GenerationToken?
    private let leaseIssuer = ReturnLeaseIssuer()
    private var terminalOutcome: NavigationOutcome?

    public init(
        driver: ExternalNavigationDriving,
        request: NavigationRequest,
        safetyStoreDirectory: URL = SafetyStore.defaultDirectory,
        authorizedToken: GenerationToken? = nil
    ) {
        self.driver = driver
        self.request = request
        self.safetyStoreDirectory = safetyStoreDirectory
        self.authorizedToken = authorizedToken
    }

    public func run() -> NavigationOutcome {
        if let terminalOutcome { return terminalOutcome }
        let result = perform()
        terminalOutcome = result
        return result
    }

    private func perform() -> NavigationOutcome {
        var goToCount = 0
        var returnDownCount = 0
        var returnUpCount = 0
        var goToAttemptCount = 0
        var returnDownAttemptCount = 0
        var returnUpAttemptCount = 0
        var returnAttempted = false

        do {
            try SafetyStore.prepare(safetyStoreDirectory)
            let lock = try CrossProcessNavigationLock.acquire(directory: safetyStoreDirectory)
            defer { lock.close() }
            try requireHost()
            let initialPanel = try validPanel(expectedToken: authorizedToken, requiresDirectory: true)
            let token = initialPanel.token
            guard initialPanel.directory.isConsistent else {
                throw NavigationError.invalidEvidence("inconsistent external directory evidence")
            }
            if initialPanel.directory.selectedRowCount > 0 {
                throw NavigationError.invalidEvidence("external panel already has a selected item")
            }
            let targetCanonical = canonical(request.targetPath)
            let targetHasItems = try directoryHasItems(request.targetPath)
            if let directoryPath = initialPanel.directory.directoryPath {
                if canonical(directoryPath) == targetCanonical {
                    return outcome(.alreadyAtTarget, "target directory already active", goToCount, returnDownCount, returnUpCount, goToAttemptCount, returnDownAttemptCount, returnUpAttemptCount)
                }
            } else {
                guard targetHasItems,
                      initialPanel.directory.listViewPresent,
                      initialPanel.directory.rowCount == 0,
                      initialPanel.directory.itemURLs.isEmpty else {
                    throw NavigationError.invalidEvidence("external directory evidence unavailable")
                }
            }
            guard targetHasItems else {
                throw NavigationError.invalidEvidence("external target directory has no AX-provable items")
            }

            try requireHost()
            goToAttemptCount += 1
            try driver.sendGoToShortcut()
            goToCount += 1
            let initialSheet = try validSheet(panel: initialPanel.element)

            try requireHost()
            let preWritePanel = try validPanel(expectedToken: token)
            guard preWritePanel.element == initialPanel.element else {
                throw NavigationError.invalidEvidence("panel changed before path write")
            }
            try driver.writePath(request.targetPath, to: initialSheet.field)
            guard try driver.readPath(field: initialSheet.field) == request.targetPath else {
                throw NavigationError.invalidEvidence("path readback mismatch")
            }

            try requireHost()
            let preFocusPanel = try validPanel(expectedToken: token)
            guard preFocusPanel.element == initialPanel.element else {
                throw NavigationError.invalidEvidence("panel changed before focus")
            }
            try driver.focus(field: initialSheet.field)
            guard try driver.isFocused(field: initialSheet.field) else {
                throw NavigationError.invalidEvidence("field did not accept focus")
            }

            var lease = try leaseIssuer.issue(token: token, nowUptime: driver.nowUptime())
            let events = try driver.makeReturnEvents()

            try requireHost()
            let finalPanel = try validPanel(expectedToken: token)
            guard finalPanel.element == initialPanel.element else {
                throw NavigationError.invalidEvidence("panel identity changed before Return")
            }
            let finalSheet = try validSheet(panel: finalPanel.element)
            guard finalSheet.sheet == initialSheet.sheet,
                  finalSheet.field == initialSheet.field else {
                throw NavigationError.invalidEvidence("go-to sheet or field identity changed")
            }
            guard try driver.isFocused(field: finalSheet.field),
                  try driver.readPath(field: finalSheet.field) == request.targetPath else {
                throw NavigationError.invalidEvidence("final focus or path mismatch")
            }

            _ = try lease.consume(nowUptime: driver.nowUptime())
            guard try GenerationTokenLedger(directory: safetyStoreDirectory).consumeIfAbsent(token) else {
                throw NavigationError.invalidEvidence("generation token already consumed")
            }

            returnAttempted = true
            returnDownAttemptCount += 1
            try driver.postReturnDown(events)
            returnDownCount += 1
            returnUpAttemptCount += 1
            try driver.postReturnUp(events)
            returnUpCount += 1

            let verification = try driver.verification(
                panel: initialPanel.element,
                token: token,
                previousDirectory: initialPanel.directory.directoryPath
            )
            guard verification.frontmostMatches,
                  verification.goSheetConfirmedAbsent,
                  verification.panel == initialPanel.element,
                  let directory = verification.directory else {
                return outcome(.unverified, "verification evidence incomplete", goToCount, returnDownCount, returnUpCount, goToAttemptCount, returnDownAttemptCount, returnUpAttemptCount)
            }
            guard directory.selectedRowCount == 0,
                  let verifiedDirectory = directory.directoryPath,
                  canonical(verifiedDirectory) == targetCanonical else {
                return outcome(.unverified, "AX directory evidence did not prove target", goToCount, returnDownCount, returnUpCount, goToAttemptCount, returnDownAttemptCount, returnUpAttemptCount)
            }
            return outcome(.succeeded, "independent external AX directory verification matched", goToCount, returnDownCount, returnUpCount, goToAttemptCount, returnDownAttemptCount, returnUpAttemptCount)
        } catch {
            let state: NavigationOutcomeState = returnAttempted ? .unverified : .aborted
            let code: NavigationOutcomeCode
            if case ExperimentAuthorizationError.insufficientCapability = error {
                code = .stageBoundary
            } else {
                code = .failure
            }
            return outcome(state, String(describing: error), goToCount, returnDownCount, returnUpCount, goToAttemptCount, returnDownAttemptCount, returnUpAttemptCount, code: code)
        }
    }

    private func requireHost() throws {
        let context = driver.hostContext()
        guard context.isTrusted,
              context.frontmostProcessIdentifier == request.expectedProcessIdentifier,
              context.bundleIdentifier == request.expectedBundleID,
              !context.isSecureInput else {
            throw NavigationError.invalidEvidence("host context mismatch")
        }
    }

    private func validPanel(expectedToken: GenerationToken?, requiresDirectory: Bool = false) throws -> ExternalPanelEvidence {
        let panel = requiresDirectory ? try driver.panel() : try driver.panelIdentity()
        guard panel.hasUniqueOpenPanel,
              !panel.isTruncated,
              panel.targetExists,
              panel.targetIsDirectory else {
            throw NavigationError.invalidEvidence("invalid external panel or target")
        }
        guard !panel.bundleIdentifier.isEmpty,
              panel.bundleIdentifier == request.expectedBundleID,
              panel.processIdentifier == request.expectedProcessIdentifier else {
            throw NavigationError.invalidEvidence("external app identity mismatch")
        }
        guard let expectedToken, panel.token == expectedToken else {
            throw NavigationError.invalidEvidence("authorized token does not match live panel")
        }
        return panel
    }

    private func validSheet(panel: AXElementIdentity) throws -> NavigationGoSheetEvidence<AXElementIdentity> {
        let sheet = try driver.goToSheet(panel: panel)
        guard sheet.panel == panel,
              sheet.isGoToWindow,
              sheet.hasUniquePathField,
              sheet.hasUniqueGoToWindow else {
            throw NavigationError.invalidEvidence("invalid go-to sheet evidence")
        }
        return sheet
    }

    private func directoryHasItems(_ path: String) throws -> Bool {
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: path) else { return false }
        return !items.isEmpty
    }

    private func canonical(_ path: String?) -> String? {
        path.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path }
    }

    private func outcome(
        _ state: NavigationOutcomeState,
        _ reason: String,
        _ goToCount: Int,
        _ returnDownCount: Int,
        _ returnUpCount: Int,
        _ goToAttemptCount: Int,
        _ returnDownAttemptCount: Int,
        _ returnUpAttemptCount: Int,
        code: NavigationOutcomeCode = .unspecified
    ) -> NavigationOutcome {
        NavigationOutcome(
            state: state,
            reason: reason,
            goToPostCount: goToCount,
            returnDownPostCount: returnDownCount,
            returnUpPostCount: returnUpCount,
            goToAttemptCount: goToAttemptCount,
            returnDownAttemptCount: returnDownAttemptCount,
            returnUpAttemptCount: returnUpAttemptCount,
            code: code
        )
    }
}

public final class ExternalManifestExperimentAuthorizing: ExperimentAuthorizing {
    private let directory: URL

    public init(directory: URL = SafetyStore.defaultDirectory) {
        self.directory = directory
    }

    public func authorize(
        manifest: ExperimentManifest,
        stage: ExperimentStage,
        context: ExperimentAuthorizationContext,
        nowUptime: Double
    ) throws -> ExperimentAuthorization {
        guard !manifest.experimentID.isEmpty,
              manifest.expiresAtUptime > manifest.createdAtUptime,
              manifest.approvalRecord == "user-approved:\(ManifestExperimentAuthorizing.digest(manifest))" else {
            throw ExperimentAuthorizationError.missingApproval
        }
        guard manifest.stage == stage else { throw ExperimentAuthorizationError.stageMismatch }
        guard nowUptime >= manifest.createdAtUptime, nowUptime < manifest.expiresAtUptime else {
            throw ExperimentAuthorizationError.expired
        }
        guard !manifest.expectedBundleID.isEmpty,
              context.bundleIdentifier == manifest.expectedBundleID else {
            throw ExperimentAuthorizationError.bundleMismatch
        }
        guard context.processIdentifier == manifest.expectedProcessIdentifier else {
            throw ExperimentAuthorizationError.processMismatch
        }
        guard manifest.token.hostInstanceID.hasPrefix("external:"),
              manifest.token.processIdentifier == manifest.expectedProcessIdentifier,
              context.token == manifest.token else {
            throw ExperimentAuthorizationError.tokenMismatch
        }
        let fixedTarget = canonical(manifest.targetPath)
        var isDirectory = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: fixedTarget, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw ExperimentAuthorizationError.targetMismatch
        }
        guard canonical(context.targetPath) == fixedTarget else {
            throw ExperimentAuthorizationError.targetMismatch
        }
        let digest = ManifestExperimentAuthorizing.digest(manifest)
        guard try ManifestConsumptionLedger(directory: directory).consumeIfAbsent(digest) else {
            throw ExperimentAuthorizationError.reusedManifest
        }
        return ExperimentAuthorization(
            experimentID: manifest.experimentID,
            stage: stage,
            token: manifest.token,
            targetPath: fixedTarget,
            expectedBundleID: manifest.expectedBundleID,
            expectedProcessIdentifier: manifest.expectedProcessIdentifier
        )
    }

    private func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }
}

public final class LiveExternalNavigationAuthorizing: ExperimentAuthorizing {
    public init() {}

    public func authorize(
        manifest: ExperimentManifest,
        stage: ExperimentStage,
        context: ExperimentAuthorizationContext,
        nowUptime: Double
    ) throws -> ExperimentAuthorization {
        guard stage == .confirm, manifest.stage == .confirm else {
            throw ExperimentAuthorizationError.stageMismatch
        }
        guard !manifest.expectedBundleID.isEmpty,
              context.bundleIdentifier == manifest.expectedBundleID else {
            throw ExperimentAuthorizationError.bundleMismatch
        }
        guard context.processIdentifier == manifest.expectedProcessIdentifier else {
            throw ExperimentAuthorizationError.processMismatch
        }
        guard manifest.token.hostInstanceID.hasPrefix("external:"),
              manifest.token.processIdentifier == manifest.expectedProcessIdentifier,
              context.token == manifest.token else {
            throw ExperimentAuthorizationError.tokenMismatch
        }
        let fixedTarget = canonical(manifest.targetPath)
        var isDirectory = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: fixedTarget, isDirectory: &isDirectory),
              isDirectory.boolValue,
              canonical(context.targetPath) == fixedTarget else {
            throw ExperimentAuthorizationError.targetMismatch
        }
        return ExperimentAuthorization(
            experimentID: "live-\(UUID().uuidString)",
            stage: stage,
            token: manifest.token,
            targetPath: fixedTarget,
            expectedBundleID: manifest.expectedBundleID,
            expectedProcessIdentifier: manifest.expectedProcessIdentifier
        )
    }

    private func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }
}

public struct ExternalExperimentResult: Codable {
    public let stage: ExperimentStage
    public let outcome: NavigationOutcome
    public let auditEvents: [NavigationAuditEvent]
    public let bundleIdentifier: String
    public let processIdentifier: Int32
    public let frontmostBefore: Int32?
    public let frontmostAfter: Int32?
    public let experimentID: String
    public let manifestDigest: String
    public let authorizedToken: GenerationToken
    public let actualToken: GenerationToken
    public let canonicalTarget: String
    public let windowNumber: Int
    public let initialDirectoryEvidence: ExternalDirectoryEvidence
    public let finalDirectoryEvidence: ExternalDirectoryEvidence?
    public let panelIdentityMatches: Bool?
    public let goToWindowCount: Int?
    public let pathFieldCount: Int?
    public let finalDirectory: String?
    public let selectedPaths: [String]
}

public final class ExternalExperimentController {
    private let reader: ExternalAXReading
    private let targetPath: String
    private let makeAudit: () -> NavigationAuditLog
    private let setter: AXMutationClient.Setter?
    private let poster: CGEventPosting
    private let authorizer: ExperimentAuthorizing
    private let safetyStore: URL
    private let hostContextProvider: (() -> NavigationHostContext)?

    public init(
        reader: ExternalAXReading,
        targetPath: String,
        makeAudit: @escaping () -> NavigationAuditLog = { NavigationAuditLog() },
        setter: AXMutationClient.Setter? = nil,
        poster: CGEventPosting = SystemCGEventPoster(),
        authorizer: ExperimentAuthorizing = DenyAllExperimentAuthorization(),
        safetyStore: URL = SafetyStore.defaultDirectory,
        hostContextProvider: (() -> NavigationHostContext)? = nil
    ) {
        self.reader = reader
        self.targetPath = targetPath
        self.makeAudit = makeAudit
        self.setter = setter
        self.poster = poster
        self.authorizer = authorizer
        self.safetyStore = safetyStore
        self.hostContextProvider = hostContextProvider
    }

    public func run(
        manifest: ExperimentManifest,
        context: ExperimentAuthorizationContext,
        nowUptime: Double
    ) throws -> ExternalExperimentResult {
        try NavigationTargetConsistency.validate(
            driverTarget: targetPath,
            requestTarget: context.targetPath
        )
        let authorization = try authorizer.authorize(
            manifest: manifest,
            stage: manifest.stage,
            context: context,
            nowUptime: nowUptime
        )
        let audit = makeAudit()
        let driver = SystemExternalNavigationDriver(
            processIdentifier: context.processIdentifier,
            reader: reader,
            targetPath: authorization.targetPath,
            mutationClient: AXMutationClient(audit: audit, context: context, setter: setter ?? { element, attribute, value in
                let status = AXUIElementSetAttributeValue(element.element, attribute as CFString, value as CFTypeRef)
                guard status == .success else { throw ExperimentAuthorizationError.authorizationDenied }
            }),
            eventBackend: CGEventBackend(
                audit: audit, poster: poster, context: context, safetyStore: safetyStore
            ),
            authorization: authorization,
            hostContextProvider: hostContextProvider
        )
        let initialPanel = try driver.panel()
        let actualToken = initialPanel.token
        let before = driver.hostContext().frontmostProcessIdentifier
        if manifest.stage == .inspect {
            guard actualToken == authorization.token else {
                throw NavigationError.invalidEvidence("authorized token does not match live panel")
            }
            let outcome = NavigationOutcome(
                state: .succeeded,
                reason: "read-only external inspection completed",
                goToPostCount: 0,
                returnDownPostCount: 0,
                returnUpPostCount: 0
            )
            return makeResult(
                manifest: manifest, authorization: authorization, actualToken: actualToken,
                initialPanel: initialPanel, outcome: outcome, auditEvents: audit.events,
                before: before, driver: driver
            )
        }
        let request = NavigationRequest(
            expectedProcessIdentifier: context.processIdentifier,
            expectedBundleID: context.bundleIdentifier,
            targetPath: authorization.targetPath,
            workingDirectory: safetyStore
        )
        let raw = ExternalNavigationSession(
            driver: driver,
            request: request,
            safetyStoreDirectory: safetyStore,
            authorizedToken: authorization.token
        ).run()
        let evaluated = evaluate(
            stage: manifest.stage,
            outcome: raw,
            experimentID: manifest.experimentID,
            auditEvents: audit.events
        )
        return makeResult(
            manifest: manifest, authorization: authorization, actualToken: actualToken,
            initialPanel: initialPanel, outcome: evaluated, auditEvents: audit.events,
            before: before, driver: driver
        )
    }

    private func makeResult(
        manifest: ExperimentManifest,
        authorization: ExperimentAuthorization,
        actualToken: GenerationToken,
        initialPanel: ExternalPanelEvidence,
        outcome: NavigationOutcome,
        auditEvents: [NavigationAuditEvent],
        before: Int32?,
        driver: SystemExternalNavigationDriver
    ) -> ExternalExperimentResult {
        let finalPanel = try? driver.panel()
        let sheets = finalPanel.flatMap { try? reader.goToSheets(panel: $0.element) } ?? []
        let fieldCount = sheets.count == 1 ? try? reader.pathFields(sheet: sheets[0]).count : nil
        return ExternalExperimentResult(
            stage: manifest.stage,
            outcome: outcome,
            auditEvents: auditEvents,
            bundleIdentifier: initialPanel.bundleIdentifier,
            processIdentifier: initialPanel.processIdentifier,
            frontmostBefore: before,
            frontmostAfter: driver.hostContext().frontmostProcessIdentifier,
            experimentID: manifest.experimentID,
            manifestDigest: ManifestExperimentAuthorizing.digest(manifest),
            authorizedToken: authorization.token,
            actualToken: actualToken,
            canonicalTarget: authorization.targetPath,
            windowNumber: initialPanel.windowNumber,
            initialDirectoryEvidence: initialPanel.directory,
            finalDirectoryEvidence: finalPanel?.directory,
            panelIdentityMatches: finalPanel?.element == initialPanel.element,
            goToWindowCount: sheets.count,
            pathFieldCount: fieldCount,
            finalDirectory: finalPanel?.directory.directoryPath,
            selectedPaths: finalPanel?.directory.selectedItemURLs ?? []
        )
    }

    private func evaluate(
        stage: ExperimentStage,
        outcome: NavigationOutcome,
        experimentID: String,
        auditEvents: [NavigationAuditEvent]
    ) -> NavigationOutcome {
        if stage == .confirm { return outcome }
        let events = auditEvents.filter { $0.experimentID == experimentID }
        let stageBoundary = outcome.code == .stageBoundary
        let noReturn = outcome.returnDownAttemptCount == 0 && outcome.returnUpAttemptCount == 0
        switch stage {
        case .goTo:
            let noPreparation = !events.contains { $0.mutation == .pathWrite || $0.mutation == .focus }
            if stageBoundary, noReturn, noPreparation, outcome.goToPostCount == 1 {
                return succeeded(outcome, reason: "external goTo stage completed without preparation")
            }
        case .prepare:
            let wrotePath = events.contains { $0.phase == .confirmed && $0.mutation == .pathWrite }
            let focused = events.contains { $0.phase == .confirmed && $0.mutation == .focus }
            if stageBoundary, noReturn, wrotePath, focused, outcome.goToPostCount == 1 {
                return succeeded(outcome, reason: "external prepare stage completed without Return")
            }
        case .inspect, .confirm:
            break
        }
        return NavigationOutcome(
            state: .unverified,
            reason: "stage boundary or evidence mismatch: \(outcome.reason)",
            goToPostCount: outcome.goToPostCount,
            returnDownPostCount: outcome.returnDownPostCount,
            returnUpPostCount: outcome.returnUpPostCount,
            goToAttemptCount: outcome.goToAttemptCount,
            returnDownAttemptCount: outcome.returnDownAttemptCount,
            returnUpAttemptCount: outcome.returnUpAttemptCount,
            code: .failure
        )
    }

    private func succeeded(_ outcome: NavigationOutcome, reason: String) -> NavigationOutcome {
        NavigationOutcome(
            state: .succeeded,
            reason: reason,
            goToPostCount: outcome.goToPostCount,
            returnDownPostCount: outcome.returnDownPostCount,
            returnUpPostCount: outcome.returnUpPostCount,
            goToAttemptCount: outcome.goToAttemptCount,
            returnDownAttemptCount: outcome.returnDownAttemptCount,
            returnUpAttemptCount: outcome.returnUpAttemptCount
        )
    }
}
