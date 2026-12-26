import AppKit
import ApplicationServices
import Foundation
import PanelProbeCore

public struct FrontmostApplication: Equatable {
    public let processIdentifier: Int32
    public let bundleIdentifier: String?
    public let localizedName: String?

    public init(processIdentifier: Int32, bundleIdentifier: String?, localizedName: String?) {
        self.processIdentifier = processIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
    }
}

public protocol FrontmostProviding {
    func frontmost() -> FrontmostApplication?
}

public struct LiveFrontmostProvider: FrontmostProviding {
    public init() {}

    public func frontmost() -> FrontmostApplication? {
        RunLoop.current.run(mode: .default, before: Date())
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return FrontmostApplication(
            processIdentifier: app.processIdentifier,
            bundleIdentifier: app.bundleIdentifier,
            localizedName: app.localizedName
        )
    }
}

public protocol PanelObserving {
    func observe(frontmostProcessIdentifier: Int32, bundleIdentifier: String) -> PanelObservation?
}

public struct LivePanelObserver: PanelObserving {
    public init() {}

    public func observe(frontmostProcessIdentifier processIdentifier: Int32, bundleIdentifier: String) -> PanelObservation? {
        guard !bundleIdentifier.isEmpty else { return nil }
        let reader = ExternalAXReadClient(processIdentifier: processIdentifier)
        do {
            let panels = try reader.openPanels()
            guard panels.count == 1, !reader.isTruncated else { return nil }
            let panel = panels[0]
            let directory = try reader.directoryEvidence(panel: panel)
            let windowNumber = try reader.windowNumber(panel: panel)
            let bootUUID = try BootSession.uuid()
            let token = ExternalPanelToken.make(
                bundleIdentifier: bundleIdentifier,
                processIdentifier: processIdentifier,
                windowNumber: windowNumber,
                bootSessionUUID: bootUUID
            )
            guard let frame = Self.frame(of: panel.element) else { return nil }
            let appName = NSRunningApplication(processIdentifier: processIdentifier)?.localizedName ?? bundleIdentifier
            return PanelObservation(
                token: token,
                bundleIdentifier: bundleIdentifier,
                processIdentifier: processIdentifier,
                appName: appName,
                windowNumber: windowNumber,
                frame: frame,
                directory: directory
            )
        } catch {
            return nil
        }
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        var positionRaw: CFTypeRef?
        var sizeRaw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionRaw) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRaw) == .success,
              let positionRaw, let sizeRaw,
              CFGetTypeID(positionRaw) == AXValueGetTypeID(),
              CFGetTypeID(sizeRaw) == AXValueGetTypeID() else {
            return nil
        }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionRaw as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeRaw as! AXValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: position, size: size)
    }
}

public final class PanelDetector {
    private let frontmostProvider: FrontmostProviding
    private let observer: PanelObserving
    private let helperBundleIdentifier: String?

    public private(set) var current: PanelObservation?
    public private(set) var lastFrontmost: FrontmostApplication?
    public var onChange: ((PanelObservation?) -> Void)?
    public var bundleFilter: ((String) -> Bool)?

    public init(
        frontmostProvider: FrontmostProviding = LiveFrontmostProvider(),
        observer: PanelObserving = LivePanelObserver(),
        helperBundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) {
        self.frontmostProvider = frontmostProvider
        self.observer = observer
        self.helperBundleIdentifier = helperBundleIdentifier
    }

    @discardableResult
    public func poll() -> PanelObservation? {
        let front = frontmostProvider.frontmost()
        lastFrontmost = front
        var next: PanelObservation?
        if let front,
           let bundle = front.bundleIdentifier,
           !bundle.isEmpty,
           bundle != helperBundleIdentifier,
           bundleFilter?(bundle) ?? true {
            next = observer.observe(frontmostProcessIdentifier: front.processIdentifier, bundleIdentifier: bundle)
        }
        let changed = next != current
        current = next
        if changed {
            onChange?(next)
        }
        return next
    }
}
