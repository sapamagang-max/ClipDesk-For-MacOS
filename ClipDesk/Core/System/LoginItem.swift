import Observation
import ServiceManagement

enum LoginItemStatus: Equatable {
    case disabled, enabled, needsApproval, unavailable
}

@MainActor
protocol LoginItemBackend {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
    func openSettings()
}

@MainActor
struct SystemLoginItem: LoginItemBackend {
    var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .notRegistered: .disabled
        case .requiresApproval: .needsApproval
        case .notFound: .unavailable
        @unknown default: .unavailable
        }
    }

    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

@Observable
@MainActor
final class LoginItem {
    private let backend: any LoginItemBackend
    private(set) var status: LoginItemStatus = .unavailable
    private(set) var operationFailed = false

    init(backend: any LoginItemBackend) { self.backend = backend }

    func refresh() { status = backend.status }

    func setEnabled(_ enabled: Bool) {
        operationFailed = false
        defer { refresh() }
        do {
            if enabled {
                if backend.status != .enabled && backend.status != .needsApproval { try backend.register() }
            } else if backend.status == .enabled || backend.status == .needsApproval {
                try backend.unregister()
            }
        } catch { operationFailed = true }
    }

    func openSettings() { backend.openSettings() }
}
