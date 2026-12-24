import Foundation
import ServiceManagement

public protocol LoginItemManaging {
    var isEnabled: Bool { get }
    func register() throws
    func unregister() throws
}

public final class SystemLoginItemManager: LoginItemManaging {
    public init() {}

    public var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public func register() throws {
        try SMAppService.mainApp.register()
    }

    public func unregister() throws {
        try SMAppService.mainApp.unregister()
    }
}

public final class LoginItemCoordinator {
    private let manager: LoginItemManaging

    public init(manager: LoginItemManaging = SystemLoginItemManager()) {
        self.manager = manager
    }

    public var isEnabled: Bool {
        manager.isEnabled
    }

    @discardableResult
    public func toggle() -> Result<Bool, Error> {
        do {
            if manager.isEnabled {
                try manager.unregister()
                return .success(false)
            } else {
                try manager.register()
                return .success(true)
            }
        } catch {
            return .failure(error)
        }
    }
}
