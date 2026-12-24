import ApplicationServices
import Foundation

public final class AXMutationClient {
    public typealias Setter = (_ element: AXElementIdentity, _ attribute: String, _ value: Any) throws -> Void

    private let audit: NavigationAuditRecording
    private let setter: Setter
    private let context: ExperimentAuthorizationContext?

    public init(audit: NavigationAuditRecording, context: ExperimentAuthorizationContext? = nil, setter: @escaping Setter = { element, attribute, value in
        let status = AXUIElementSetAttributeValue(element.element, attribute as CFString, value as CFTypeRef)
        guard status == .success else { throw ExperimentAuthorizationError.authorizationDenied }
    }) {
        self.audit = audit
        self.setter = setter
        self.context = context
    }

    public func writePath(_ path: String, to field: AXElementIdentity, authorization: ExperimentAuthorization?) throws {
        guard let authorization, let context else { throw ExperimentAuthorizationError.authorizationDenied }
        try authorization.consume(.pathWrite, context: context)
        audit.record(NavigationAuditEvent(phase: .attempted, mutation: .pathWrite, experimentID: authorization.experimentID))
        try setter(field, kAXValueAttribute, path)
        audit.record(NavigationAuditEvent(phase: .confirmed, mutation: .pathWrite, experimentID: authorization.experimentID))
    }

    public func focus(field: AXElementIdentity, authorization: ExperimentAuthorization?) throws {
        guard let authorization, let context else { throw ExperimentAuthorizationError.authorizationDenied }
        try authorization.consume(.focus, context: context)
        audit.record(NavigationAuditEvent(phase: .attempted, mutation: .focus, experimentID: authorization.experimentID))
        try setter(field, kAXFocusedAttribute, kCFBooleanTrue as Any)
        audit.record(NavigationAuditEvent(phase: .confirmed, mutation: .focus, experimentID: authorization.experimentID))
    }
}
