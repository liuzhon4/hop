import Foundation

public enum AuthorizationMode: Equatable, Sendable {
    case globalOverride
    case perApp
    case legacy
    case notAuthorized
}

public struct AccessibilityStatusInputs: Equatable, Sendable {
    public let perTargetSupported: Bool
    public let globalOverride: Bool
    public let anyAccess: Bool
    public let finderTrusted: Bool
    public let lastExternalBundleIdentifier: String?
    public let lastExternalTrusted: Bool
    public let canPostEvents: Bool

    public init(
        perTargetSupported: Bool,
        globalOverride: Bool,
        anyAccess: Bool,
        finderTrusted: Bool,
        lastExternalBundleIdentifier: String?,
        lastExternalTrusted: Bool,
        canPostEvents: Bool
    ) {
        self.perTargetSupported = perTargetSupported
        self.globalOverride = globalOverride
        self.anyAccess = anyAccess
        self.finderTrusted = finderTrusted
        self.lastExternalBundleIdentifier = lastExternalBundleIdentifier
        self.lastExternalTrusted = lastExternalTrusted
        self.canPostEvents = canPostEvents
    }
}

public struct AccessibilityStatus: Equatable, Sendable {
    public let inputs: AccessibilityStatusInputs

    public init(inputs: AccessibilityStatusInputs) {
        self.inputs = inputs
    }

    public var mode: AuthorizationMode {
        AccessibilityStatusEvaluator.mode(for: inputs)
    }

    public var showsPostEventWarning: Bool {
        inputs.perTargetSupported && mode == .perApp && !inputs.canPostEvents
    }

    public var isAuthorized: Bool {
        mode != .notAuthorized
    }
}

public enum AccessibilityStatusEvaluator {
    public static let systemSettingsBundleIdentifier = "com.apple.systempreferences"

    public static func mode(for inputs: AccessibilityStatusInputs) -> AuthorizationMode {
        if !inputs.perTargetSupported {
            return inputs.anyAccess ? .legacy : .notAuthorized
        }
        if inputs.globalOverride {
            return .globalOverride
        }
        if inputs.anyAccess {
            return .perApp
        }
        return .notAuthorized
    }

    public static func isTrackableExternalBundle(_ bundleIdentifier: String?, selfBundleIdentifier: String?) -> Bool {
        guard let bundle = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !bundle.isEmpty else {
            return false
        }
        if let selfBundle = selfBundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), bundle == selfBundle {
            return false
        }
        if bundle == systemSettingsBundleIdentifier {
            return false
        }
        return true
    }
}

public enum LaunchGuidePolicy {
    public static func shouldOpenSettings(firstRun: Bool, versionChanged: Bool, authorized: Bool) -> Bool {
        !authorized && (firstRun || versionChanged)
    }
}
