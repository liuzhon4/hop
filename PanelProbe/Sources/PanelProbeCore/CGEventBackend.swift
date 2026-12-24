import CoreGraphics
import Foundation

public protocol CGEventPosting: AnyObject {
    func postGoTo() throws
    func makeReturnEvents() throws -> NavigationReturnEvents
    func postReturnDown(_ events: NavigationReturnEvents) throws
    func postReturnUp(_ events: NavigationReturnEvents) throws
}

public final class CGEventBackend {
    private let audit: NavigationAuditRecording
    private let poster: CGEventPosting
    private let context: ExperimentAuthorizationContext?
    private let safetyStore: URL

    public init(
        audit: NavigationAuditRecording,
        poster: CGEventPosting,
        context: ExperimentAuthorizationContext? = nil,
        safetyStore: URL = SafetyStore.defaultDirectory
    ) {
        self.audit = audit
        self.poster = poster
        self.context = context
        self.safetyStore = safetyStore
    }

    public func sendGoToShortcut(authorization: ExperimentAuthorization?) throws {
        guard let authorization, let context else { throw ExperimentAuthorizationError.authorizationDenied }
        try authorization.consume(.goTo, context: context)
        audit.record(NavigationAuditEvent(phase: .attempted, mutation: .goTo, experimentID: authorization.experimentID))
        try poster.postGoTo()
        audit.record(NavigationAuditEvent(phase: .confirmed, mutation: .goTo, experimentID: authorization.experimentID))
    }

    public func makeReturnEvents(authorization: ExperimentAuthorization?) throws -> NavigationReturnEvents {
        guard let authorization, let context else { throw ExperimentAuthorizationError.authorizationDenied }
        try authorization.consume(.returnCreate, context: context)
        return try poster.makeReturnEvents()
    }

    public func postReturnDown(_ events: NavigationReturnEvents, authorization: ExperimentAuthorization?) throws {
        guard let authorization, let context else { throw ExperimentAuthorizationError.authorizationDenied }
        try authorization.consume(.returnDown, context: context)
        guard try GenerationTokenLedger(directory: safetyStore).contains(authorization.token) else {
            throw ExperimentAuthorizationError.authorizationDenied
        }
        audit.record(NavigationAuditEvent(phase: .attempted, mutation: .returnDown, experimentID: authorization.experimentID))
        try poster.postReturnDown(events)
        audit.record(NavigationAuditEvent(phase: .confirmed, mutation: .returnDown, experimentID: authorization.experimentID))
    }

    public func postReturnUp(_ events: NavigationReturnEvents, authorization: ExperimentAuthorization?) throws {
        guard let authorization, let context else { throw ExperimentAuthorizationError.authorizationDenied }
        try authorization.consume(.returnUp, context: context)
        guard try GenerationTokenLedger(directory: safetyStore).contains(authorization.token) else {
            throw ExperimentAuthorizationError.authorizationDenied
        }
        audit.record(NavigationAuditEvent(phase: .attempted, mutation: .returnUp, experimentID: authorization.experimentID))
        try poster.postReturnUp(events)
        audit.record(NavigationAuditEvent(phase: .confirmed, mutation: .returnUp, experimentID: authorization.experimentID))
    }
}

public final class SystemCGEventPoster: CGEventPosting {
    var returnEvents: [UUID: (down: CGEvent, up: CGEvent)] = [:]
    private var downConsumed: Set<UUID> = []

    public init() {}

    // CGEvent(keyboardEventSource: .hidSystemState) inherits the current HID modifier
    // flags, and a synthetic Cmd-Shift-G leaves Cmd-Shift latched. Always set flags
    // explicitly so Return is never posted as Cmd-Shift-Return.
    static func makeEventPair(virtualKey: CGKeyCode, flags: CGEventFlags) throws -> (down: CGEvent, up: CGEvent) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false) else {
            throw ExperimentAuthorizationError.authorizationDenied
        }
        down.flags = flags
        up.flags = flags
        return (down, up)
    }

    public func postGoTo() throws {
        let pair = try Self.makeEventPair(virtualKey: 5, flags: [.maskCommand, .maskShift])
        pair.down.post(tap: .cghidEventTap)
        pair.up.post(tap: .cghidEventTap)
    }

    public func makeReturnEvents() throws -> NavigationReturnEvents {
        let pair = try Self.makeEventPair(virtualKey: 36, flags: [])
        let events = NavigationReturnEvents()
        returnEvents[events.id] = pair
        return events
    }

    public func postReturnDown(_ events: NavigationReturnEvents) throws {
        guard let pair = returnEvents[events.id], !downConsumed.contains(events.id) else {
            throw ExperimentAuthorizationError.authorizationDenied
        }
        downConsumed.insert(events.id)
        pair.down.post(tap: .cghidEventTap)
    }

    public func postReturnUp(_ events: NavigationReturnEvents) throws {
        guard let pair = returnEvents.removeValue(forKey: events.id) else {
            throw ExperimentAuthorizationError.authorizationDenied
        }
        pair.up.post(tap: .cghidEventTap)
    }
}
