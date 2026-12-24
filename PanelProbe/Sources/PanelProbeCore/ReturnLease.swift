import Foundation

public enum ReturnLeaseError: Error {
    case alreadyIssued
    case alreadyConsumed
    case expired
}

public struct ReturnLease {
    public static let lifetime: Double = 0.500
    public let token: GenerationToken
    public let issuedAtUptime: Double
    private var consumed = false

    private init(token: GenerationToken, issuedAtUptime: Double) {
        self.token = token
        self.issuedAtUptime = issuedAtUptime
    }

    public static func issue(token: GenerationToken, nowUptime: Double) -> ReturnLease {
        ReturnLease(token: token, issuedAtUptime: nowUptime)
    }

    public mutating func consume(nowUptime: Double) throws -> Bool {
        guard !consumed else { throw ReturnLeaseError.alreadyConsumed }
        guard nowUptime < issuedAtUptime + Self.lifetime else {
            consumed = true
            throw ReturnLeaseError.expired
        }
        consumed = true
        return true
    }
}

public final class ReturnLeaseIssuer {
    private var issued = false

    public init() {}

    public func issue(token: GenerationToken, nowUptime: Double) throws -> ReturnLease {
        guard !issued else { throw ReturnLeaseError.alreadyIssued }
        issued = true
        return ReturnLease.issue(token: token, nowUptime: nowUptime)
    }
}
