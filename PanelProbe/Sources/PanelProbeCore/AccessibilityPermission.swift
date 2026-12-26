import ApplicationServices
import Foundation

public enum AccessibilityPermission {
    public static let finderBundleIdentifier = "com.apple.finder"

    /// Bundle IDs to check before Hop will read Finder windows or the frontmost app's panel.
    public static func requiredTargets(
        frontmostBundleIdentifier: String?,
        excluding excludedBundleIdentifier: String?
    ) -> [String] {
        var candidates = [finderBundleIdentifier]
        if let frontmostBundleIdentifier {
            candidates.append(frontmostBundleIdentifier)
        }
        return normalizedTargets(candidates).filter { $0 != excludedBundleIdentifier }
    }

    /// Bundle IDs to ask the system about on macOS 27.3+: Finder, the frontmost app and other
    /// regular running apps. The user still picks which of them Hop may control.
    public static func requestTargets(
        frontmostBundleIdentifier: String?,
        runningRegularBundleIdentifiers: [String],
        excluding excludedBundleIdentifier: String?
    ) -> [String] {
        var candidates = [finderBundleIdentifier]
        if let frontmostBundleIdentifier {
            candidates.append(frontmostBundleIdentifier)
        }
        candidates.append(contentsOf: runningRegularBundleIdentifiers)
        return normalizedTargets(candidates).filter { $0 != excludedBundleIdentifier }
    }

    public static func normalizedTargets(_ bundleIdentifiers: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in bundleIdentifiers {
            let identifier = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !identifier.isEmpty, seen.insert(identifier).inserted else { continue }
            result.append(identifier)
        }
        return result
    }

    /// Whether this process may send Accessibility requests to every listed app.
    /// On macOS 27.3+ this asks per target app, so Hop never has to request control of all apps.
    public static func isTrusted(for targetBundleIdentifiers: [String]) -> Bool {
        let targets = normalizedTargets(targetBundleIdentifiers)
        if #available(macOS 27.3, *) {
            guard !targets.isEmpty else { return AXIsProcessTrusted() }
            let options: [String: Any] = [
                kAXTrustedCheckOptionTargetBundleIdentifier as String: targets
            ]
            return AXIsProcessTrustedWithOptions(options as CFDictionary)
        }
        return AXIsProcessTrusted()
    }

    /// Whether this process is trusted for all applications (Override System Protections) on
    /// macOS 27.3+; on earlier systems this is the single global Accessibility grant.
    public static func isTrustedForAllApplications() -> Bool {
        if #available(macOS 27.3, *) {
            let options: [String: Any] = [
                kAXTrustedCheckOptionTargetBundleIdentifier as String: kAXTrustedCheckTargetAllApplications as String
            ]
            return AXIsProcessTrustedWithOptions(options as CFDictionary)
        }
        return AXIsProcessTrusted()
    }

    /// Requests access. macOS 27.3+ only asks about the listed target apps ("Choose Apps"
    /// in System Settings); earlier systems show the single global Accessibility prompt.
    @discardableResult
    public static func requestAccess(for targetBundleIdentifiers: [String]) -> Bool {
        let targets = normalizedTargets(targetBundleIdentifiers)
        if #available(macOS 27.3, *) {
            guard !targets.isEmpty else { return false }
            let options: [String: Any] = [
                "AXTrustedCheckOptionPrompt": true,
                kAXTrustedCheckOptionTargetBundleIdentifier as String: targets
            ]
            return AXIsProcessTrustedWithOptions(options as CFDictionary)
        }
        let options: [String: Any] = ["AXTrustedCheckOptionPrompt": true]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}
