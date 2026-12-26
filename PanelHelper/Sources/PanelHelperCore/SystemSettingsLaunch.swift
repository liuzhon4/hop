import Foundation

public enum SystemSettingsLaunch {
    public static let accessibilityURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!

    /// Asks the system for accessibility access and always opens the settings pane afterwards.
    /// Users who are already authorized still need the pane to inspect or switch authorization
    /// modes, so a `true` result from `requestAccess` must never suppress opening it.
    @discardableResult
    public static func openAccessibilityPane(
        requestAccess: () -> Bool,
        openURL: (URL) -> Void
    ) -> Bool {
        let trusted = requestAccess()
        openURL(accessibilityURL)
        return trusted
    }
}
