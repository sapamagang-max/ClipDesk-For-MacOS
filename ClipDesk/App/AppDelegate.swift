import AppKit
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private(set) var statusItem: NSStatusItem?
    private let coordinator: AppCoordinator
    private let shortcut: GlobalShortcut
    private let loginItem: LoginItem
    private let directPaste: DirectPaste
    private lazy var proxy = ProxySwitcher(defaults: .standard, openSystemSettings: {
        let workspace = NSWorkspace.shared
        if let networkURL = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension"),
           workspace.open(networkURL) {
            return true
        }
        guard let settings = workspace.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") else {
            return false
        }
        return workspace.open(settings)
    })
    private var isTerminatingAfterReset = false
    private var restoreFocusOnClose = false
    private var previousApplication: NSRunningApplication?
    private lazy var expandedController = ExpandedWorkspaceWindowController(
        coordinator: coordinator,
        directPaste: directPaste,
        proxy: proxy,
        openProxySettings: { [weak self] in self?.openPopoverSettings(.proxy) }
    )

    private(set) lazy var popover: NSPopover = {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.hasFullSizeContent = false
        popover.contentViewController = hostingController
        popover.contentSize = Self.panelSize(for: nil)
        return popover
    }()

    private lazy var hostingController: NSHostingController<FoundationPanel> = {
        let controller = NSHostingController(rootView: makeFoundationPanel())
        // AppKit owns the outer size. SwiftUI scrolls tall content inside those bounds.
        controller.sizingOptions = []
        return controller
    }()

    private func makeFoundationPanel(openSettingsSignal: UUID = UUID(),
                                     section: SettingsPanel.Section = .general) -> FoundationPanel {
        FoundationPanel(
            coordinator: coordinator,
            shortcut: shortcut,
            loginItem: loginItem,
            directPaste: directPaste,
            proxy: proxy,
            openExpanded: { [weak self] tab in self?.openExpandedWindow(tab: tab) },
            openSettingsSignal: openSettingsSignal,
            requestedSettingsSection: section
        )
    }

    private func openExpandedWindow(tab: WorkspaceTab) {
        restoreFocusOnClose = false
        let screen = statusItem?.button?.window?.screen ?? NSScreen.main
        if popover.isShown { popover.performClose(nil) }
        expandedController.show(tab: tab, relativeTo: screen)
    }

    private func openPopoverSettings(_ section: SettingsPanel.Section) {
        hostingController.rootView = makeFoundationPanel(openSettingsSignal: UUID(), section: section)
        if !popover.isShown, let button = statusItem?.button {
            NSApplication.shared.activate()
            let screen = button.window?.screen ?? NSScreen.main
            popover.contentSize = Self.panelSize(for: screen?.visibleFrame)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    static func panelSize(for visibleFrame: CGRect?) -> CGSize {
        let frame = visibleFrame ?? CGRect(x: 0, y: 0, width: 800, height: 600)
        return CGSize(width: min(390, max(1, frame.width - 24)),
                      height: min(510, max(1, frame.height - 52)))
    }

    init(coordinator: AppCoordinator, shortcut: GlobalShortcut, loginItem: LoginItem, directPaste: DirectPaste) {
        self.coordinator = coordinator
        self.shortcut = shortcut
        self.loginItem = loginItem
        self.directPaste = directPaste
        super.init()
    }

    static func main() {
        LegacySandboxMigration.migrateIfNeeded(bundleID: Bundle.main.bundleIdentifier ?? "", defaults: .standard)
        let app = NSApplication.shared
        let coordinator = AppCoordinator(
            defaults: .standard,
            openStore: { limits in
                guard let bundleID = Bundle.main.bundleIdentifier else { throw SecurityFailure.invalidKeyMaterial }
                return try await LocalRepository.open(at: .applicationSupport,
                                                      keychain: KeychainService(service: bundleID), limits: limits)
            },
            eraseStore: {
                guard let bundleID = Bundle.main.bundleIdentifier else { throw SecurityFailure.invalidKeyMaterial }
                try await LocalRepository.erase(at: .applicationSupport, keychain: KeychainService(service: bundleID))
            },
            makeClipboard: { SystemClipboardBoard(pasteboard: .general) },
            frontmost: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
            requestPermission: { _ = NSPasteboard.general.types },
            inspectPermission: inspectSystemPasteboardPermission
        )
        let delegate = AppDelegate(coordinator: coordinator,
                                   shortcut: GlobalShortcut(defaults: .standard, backend: CarbonShortcutBackend()),
                                   loginItem: LoginItem(backend: SystemLoginItem()),
                                   directPaste: DirectPaste(defaults: .standard, backend: SystemPasteEventBackend()))
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private static func inspectSystemPasteboardPermission() -> AppCoordinator.Permission {
        guard #available(macOS 15.4, *) else { return .allowed }
        // This explicit check inspects policy only. It never requests clipboard items.
        switch NSPasteboard.general.accessBehavior {
        case .alwaysAllow: return .allowed
        case .alwaysDeny: return .denied
        case .ask, .default: return .requiresUserAction
        @unknown default: return .requiresUserAction
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        let notifications = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            notifications.addObserver(self, selector: #selector(suspendCapture), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.screensDidWakeNotification] {
            notifications.addObserver(self, selector: #selector(resumeSession), name: name, object: nil)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            Task { await DragFiles.shared.cleanupAfterLaunch() }
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        statusItem = item
        coordinator.statusDidChange = { [weak self] in self?.updateStatusItem() }
        proxy.statusDidChange = { [weak self] in self?.updateStatusItem() }
        coordinator.closePanel = { [weak self] in self?.closePanelReturningFocus() }
        coordinator.scheduleDirectPaste = { [weak self] clipboardUnchanged in
            guard let self else { return false }
            let target = previousApplication
            return directPaste.schedule(pid: target?.processIdentifier,
                                        targetExists: { target?.isTerminated == false },
                                        clipboardUnchanged: clipboardUnchanged)
        }
        coordinator.start()
        shortcut.togglePanel = { [weak self] in self?.togglePanel() }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            shortcut.start()
            proxy.startMonitoringIfNeeded()
            Task { await proxy.refresh() }
        }
    }

    @objc func togglePanel() {
        guard coordinator.sessionBlocks.isEmpty else { return }
        switch coordinator.appearance {
        case .system: popover.appearance = nil
        case .light: popover.appearance = NSAppearance(named: .aqua)
        case .dark: popover.appearance = NSAppearance(named: .darkAqua)
        }
        if popover.isShown {
            closePanelReturningFocus()
        } else if expandedController.isVisible {
            expandedController.closeAnimated()
        } else if let button = statusItem?.button {
            directPaste.cancel()
            let frontmost = NSWorkspace.shared.frontmostApplication
            if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                previousApplication = frontmost
            }
            restoreFocusOnClose = false
            NSApplication.shared.activate()
            let screen = button.window?.screen ?? NSScreen.main
            popover.contentSize = Self.panelSize(for: screen?.visibleFrame)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    func popoverDidShow(_ notification: Notification) {
        hostingController.view.window?.makeKey()
        coordinator.panelOpened()
        Task { await proxy.refresh() }
    }

    private func closePanelReturningFocus() {
        restoreFocusOnClose = true
        popover.performClose(nil)
        if coordinator.workspaceHasUnsavedChanges { restoreFocusOnClose = false }
    }

    func applicationDidResignActive(_ notification: Notification) {
        guard popover.isShown else { return }
        restoreFocusOnClose = false
        popover.performClose(nil)
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        coordinator.allowPanelClose()
    }

    func popoverDidClose(_ notification: Notification) {
        coordinator.panelClosed()
        proxy.invalidate()
        let previous = previousApplication
        previousApplication = nil
        let shouldRestore = restoreFocusOnClose
        restoreFocusOnClose = false
        if shouldRestore, NSApplication.shared.isActive, coordinator.sessionBlocks.isEmpty {
            previous?.activate(options: [])
        }
        directPaste.deliverAfterClosingPanel()
    }

    @objc private func suspendCapture(_ notification: Notification) {
        proxy.invalidate(reason: .sessionSuspended)
        switch notification.name {
        case NSWorkspace.sessionDidResignActiveNotification: coordinator.suspendSession(.inactive)
        case NSWorkspace.screensDidSleepNotification: coordinator.suspendSession(.display)
        default: coordinator.suspendSession(.sleep)
        }
        previousApplication = nil
        directPaste.cancel()
        if popover.isShown { popover.close() }
        expandedController.closeImmediately()
    }

    @objc private func resumeSession(_ notification: Notification) {
        switch notification.name {
        case NSWorkspace.sessionDidBecomeActiveNotification: coordinator.resumeSession(.inactive)
        case NSWorkspace.screensDidWakeNotification: coordinator.resumeSession(.display)
        default: coordinator.resumeSession(.sleep)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if coordinator.resetting {
            guard !isTerminatingAfterReset else { return .terminateLater }
            isTerminatingAfterReset = true
            Task {
                await coordinator.waitForReset()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        return coordinator.allowPanelClose() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        shortcut.stop()
        directPaste.cancel()
        proxy.stopMonitoring()
        proxy.statusDidChange = nil
        proxy.invalidate(reason: .sessionSuspended)
        coordinator.statusDidChange = nil
        coordinator.stop()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        let symbol: String
        let description: String
        switch coordinator.monitoringReadiness {
        case .sessionInactive:
            symbol = "pause"
            description = "Sesi macOS tidak aktif"
        case .notConsented, .stopped:
            symbol = "clipboard"
            description = "Riwayat nonaktif"
        case .paused:
            symbol = "pause"
            description = "Riwayat dijeda"
        case .permissionDenied:
            symbol = "hand.raised"
            description = "Izin clipboard ditolak"
        case .securityUnavailable:
            switch coordinator.security {
            case .missingKey, .keychainUnavailable, .storageUnavailable, .corruptData, .resetPending, .resetting:
                symbol = "exclamationmark.triangle"
                description = "Penyimpanan tidak tersedia"
            default:
                symbol = "lock"
                description = "Penyimpanan belum siap"
            }
        case .awaitingPermission:
            symbol = "hand.raised"
            description = "Izin clipboard belum dikonfirmasi"
        case .ready:
            symbol = "clipboard"
            description = coordinator.isCapturing ? "Perekaman aktif" : "Perekaman berhenti"
        }

        var proxySuffix = ""
        if proxy.enabled {
            switch proxy.officeWiFiStatus {
            case .alignedOffice(let ssid):
                proxySuffix = " · \(ssid) (Mode Kerja aktif)"
            case .officeWithoutProxy(let ssid):
                proxySuffix = " · Perhatian: \(ssid) tanpa proxy"
            case .externalWithProxy(let ssid):
                proxySuffix = " · Perhatian: proxy aktif di \(ssid)"
            case .externalNormal, .disconnected, .unavailable:
                if proxy.status == .enabled {
                    proxySuffix = " · Mode Kerja aktif"
                }
            }
        }
        let label = "ClipDesk · \(description)\(proxySuffix)"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        image?.isTemplate = true
        button.image = image
        button.title = image == nil ? "CD" : ""
        button.setAccessibilityLabel(label)
        button.toolTip = label
    }
}
