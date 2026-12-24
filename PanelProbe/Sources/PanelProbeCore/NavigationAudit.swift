import Foundation

public enum NavigationAuditMutation: String, Codable {
    case goTo
    case pathWrite
    case focus
    case returnCreate
    case returnDown
    case returnUp
}

public enum NavigationAuditPhase: String, Codable {
    case attempted
    case confirmed
}

public struct NavigationAuditEvent: Codable, Equatable {
    public let phase: NavigationAuditPhase
    public let mutation: NavigationAuditMutation
    public let experimentID: String

    public init(phase: NavigationAuditPhase, mutation: NavigationAuditMutation, experimentID: String) {
        self.phase = phase
        self.mutation = mutation
        self.experimentID = experimentID
    }
}

public protocol NavigationAuditRecording: AnyObject {
    func record(_ event: NavigationAuditEvent)
}

public final class NavigationAuditLog: NavigationAuditRecording {
    public private(set) var events: [NavigationAuditEvent] = []
    public init() {}
    public func record(_ event: NavigationAuditEvent) {
        events.append(event)
    }
}

public enum NavigationTargetError: Error {
    case emptyTarget
    case mismatchedTarget
}

public enum NavigationTargetConsistency {
    public static func validate(driverTarget: String, requestTarget: String) throws {
        guard !driverTarget.isEmpty, !requestTarget.isEmpty else { throw NavigationTargetError.emptyTarget }
        guard canonical(driverTarget) == canonical(requestTarget) else {
            throw NavigationTargetError.mismatchedTarget
        }
    }

    private static func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }
}

public enum HeartbeatError: Error {
    case nonAdvancingSequence
    case nonAdvancingTimestamp
    case staleStatus
}

public struct HeartbeatEvidence {
    public let sequenceDelta: UInt64
    public let statusAge: Double

    public init(sequenceDelta: UInt64, statusAge: Double) {
        self.sequenceDelta = sequenceDelta
        self.statusAge = statusAge
    }

    public static func compare(
        first: PanelHostStatus,
        second: PanelHostStatus,
        observedAtUptime: Double,
        maximumAge: Double
    ) throws -> HeartbeatEvidence {
        guard second.writeSequence > first.writeSequence else {
            throw HeartbeatError.nonAdvancingSequence
        }
        guard second.updatedAtUptime >= first.updatedAtUptime else {
            throw HeartbeatError.nonAdvancingTimestamp
        }
        let age = observedAtUptime - second.updatedAtUptime
        guard age >= 0, age <= maximumAge else { throw HeartbeatError.staleStatus }
        return HeartbeatEvidence(
            sequenceDelta: second.writeSequence - first.writeSequence,
            statusAge: age
        )
    }
}
