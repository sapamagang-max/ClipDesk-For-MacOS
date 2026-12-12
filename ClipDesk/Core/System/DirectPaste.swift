import AppKit
import Carbon
import CoreGraphics
import Observation

@MainActor
protocol PasteEventBackend {
    var frontmostPID: pid_t? { get }
    var hasPermission: Bool { get }
    var secureInput: Bool { get }
    func requestPermission()
    func sendPaste(to pid: pid_t) -> Bool
}

@MainActor
struct SystemPasteEventBackend: PasteEventBackend {
    var frontmostPID: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    var hasPermission: Bool { CGPreflightPostEventAccess() }
    var secureInput: Bool { IsSecureEventInputEnabled() }

    func requestPermission() { _ = CGRequestPostEventAccess() }

    func sendPaste(to pid: pid_t) -> Bool {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }
}

@Observable
@MainActor
final class DirectPaste {
    enum Notice: Equatable {
        case permissionMissing, unavailableTarget, secureInput, clipboardChanged, sent
    }

    private static let key = "clipdesk.directPaste"
    private let defaults: UserDefaults
    private let backend: any PasteEventBackend
    private let ownPID: pid_t

    private struct Request {
        let pid: pid_t
        let targetExists: @MainActor () -> Bool
        let clipboardUnchanged: @MainActor () -> Bool
    }

    @ObservationIgnored private var pending: Request?
    @ObservationIgnored private var delivery: Task<Void, Never>?
    private(set) var isEnabled: Bool
    private(set) var hasPermission = false
    private(set) var notice: Notice?

    init(defaults: UserDefaults, backend: any PasteEventBackend,
         ownPID: pid_t = ProcessInfo.processInfo.processIdentifier) {
        self.defaults = defaults
        self.backend = backend
        self.ownPID = ownPID
        isEnabled = defaults.bool(forKey: Self.key)
    }

    func refreshPermission() { hasPermission = backend.hasPermission }

    func requestPermission() {
        backend.requestPermission()
        refreshPermission()
    }

    func setEnabled(_ enabled: Bool) {
        refreshPermission()
        guard !enabled || hasPermission else { return }
        defaults.set(enabled, forKey: Self.key)
        isEnabled = enabled
        if !enabled { cancel(); notice = nil }
    }

    func schedule(pid: pid_t?, targetExists: @escaping @MainActor () -> Bool,
                  clipboardUnchanged: @escaping @MainActor () -> Bool) -> Bool {
        cancel()
        notice = nil
        guard isEnabled else { return false }
        refreshPermission()
        guard hasPermission else { notice = .permissionMissing; return false }
        guard let pid, pid > 0, pid != ownPID, targetExists(),
              backend.frontmostPID == ownPID || backend.frontmostPID == pid
        else { notice = .unavailableTarget; return false }
        guard !backend.secureInput else { notice = .secureInput; return false }
        pending = Request(pid: pid, targetExists: targetExists, clipboardUnchanged: clipboardUnchanged)
        return true
    }

    @discardableResult
    func deliverAfterClosingPanel() -> Task<Void, Never>? {
        guard let request = pending else { return nil }
        pending = nil
        let task = Task { [weak self] in
            // AppKit/cooperative activation may take a short time after popover dismissal,
            // especially when returning focus to browsers or Electron apps.
            for _ in 0..<10 {
                do { try await Task.sleep(for: .milliseconds(60)) }
                catch { return }
                guard let self, !Task.isCancelled, self.isEnabled else { return }
                if self.backend.frontmostPID == request.pid { break }
                if self.backend.frontmostPID != self.ownPID {
                    self.notice = .unavailableTarget
                    return
                }
            }
            guard let self, !Task.isCancelled, self.isEnabled else { return }
            self.refreshPermission()
            guard self.hasPermission else { self.notice = .permissionMissing; return }
            guard request.targetExists(), self.backend.frontmostPID == request.pid else {
                self.notice = .unavailableTarget
                return
            }
            guard !self.backend.secureInput else { self.notice = .secureInput; return }
            guard request.clipboardUnchanged() else { self.notice = .clipboardChanged; return }
            self.notice = self.backend.sendPaste(to: request.pid) ? .sent : .unavailableTarget
        }
        delivery = task
        return task
    }

    func cancel() {
        pending = nil
        delivery?.cancel()
        delivery = nil
    }
}
