import AppKit
import Carbon
import Security
import SwiftUI
import XCTest
@testable import ClipDesk

final class BootstrapTests: XCTestCase {
    @MainActor
    func testMenuBarAgentAndPopoverLifecycleWithIsolatedAnchor() throws {
        let app = NSApplication.shared
        XCTAssertTrue(app.delegate is AppDelegate)
        XCTAssertEqual(app.activationPolicy(), .accessory)
        XCTAssertFalse(app.windows.contains { $0.isVisible && $0.canBecomeMain })
        let suite = "clipdesk.test.menu-bar." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = AppCoordinator(defaults: defaults, openStore: { _ in
            XCTFail("First-launch menu bar smoke must not open storage")
            throw StorageFailure.unavailable
        }, inspectPermission: { .denied })
        let delegate = AppDelegate(coordinator: coordinator,
                                   shortcut: GlobalShortcut(defaults: defaults, backend: CarbonShortcutBackend()),
                                   loginItem: LoginItem(backend: SystemLoginItem()),
                                   directPaste: DirectPaste(defaults: defaults, backend: DeniedPasteBackend()))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }

        let button = try XCTUnwrap(delegate.statusItem?.button)
        XCTAssertNotNil(button.image)
        XCTAssertFalse(delegate.popover.isShown)

        // Status items may be outside the visible menu bar on a test host.
        let anchorWindow = NSWindow(contentRect: CGRect(x: 40, y: 320, width: 24, height: 24),
                                    styleMask: .borderless, backing: .buffered, defer: false)
        anchorWindow.isReleasedWhenClosed = false
        anchorWindow.orderFrontRegardless()
        defer { anchorWindow.close() }
        let anchor = try XCTUnwrap(anchorWindow.contentView)
        delegate.popover.animates = false

        var displayTimes: [Duration] = []
        let clock = ContinuousClock()
        for trial in 0...30 {
            let didShow = expectation(forNotification: NSPopover.didShowNotification, object: delegate.popover)
            let start = clock.now
            delegate.popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
            wait(for: [didShow], timeout: 2)
            if trial > 0 { displayTimes.append(start.duration(to: clock.now)) }
            guard delegate.popover.isShown else { XCTFail("Fixture popover could not open"); return }
            let didClose = expectation(forNotification: NSPopover.didCloseNotification, object: delegate.popover)
            if trial.isMultiple(of: 2) {
                delegate.applicationDidResignActive(Notification(name: NSApplication.didResignActiveNotification))
            } else {
                XCTAssertTrue(app.sendAction(try XCTUnwrap(button.action), to: button.target, from: button))
            }
            wait(for: [didClose], timeout: 2)
            guard !delegate.popover.isShown else { XCTFail("Fixture popover could not close"); return }
        }
        let p95 = displayTimes.sorted()[28].components
        print("PHASE6 warm onboarding popover: p95 \(p95.seconds * 1_000 + p95.attoseconds / 1_000_000_000_000_000) ms, n=\(displayTimes.count)")
    }

    @MainActor
    func testPopoverSizeFitsSmallAndLargeDisplays() {
        XCTAssertEqual(AppDelegate.panelSize(for: CGRect(x: 0, y: 0, width: 1_440, height: 850)),
                       CGSize(width: 390, height: 510))
        XCTAssertEqual(AppDelegate.panelSize(for: CGRect(x: -800, y: 50, width: 360, height: 420)),
                       CGSize(width: 336, height: 368))
    }

    @MainActor
    func testSettingsLayoutKeepsAllSectionsWithinPopoverWidth() throws {
        let suite = "clipdesk.test.panel-layout." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppCoordinator.Consent.history.rawValue, forKey: AppCoordinator.consentKey)
        defaults.set(true, forKey: AppCoordinator.pauseKey)
        let coordinator = AppCoordinator(defaults: defaults, openStore: { _ in
            XCTFail("A layout fixture must not open storage")
            throw StorageFailure.unavailable
        }, inspectPermission: { .denied })
        let shortcut = GlobalShortcut(defaults: defaults, backend: CarbonShortcutBackend())
        let login = LoginItem(backend: SystemLoginItem())
        let paste = DirectPaste(defaults: defaults, backend: DeniedPasteBackend())

        let network = NetworkSwitcher(defaults: defaults)
        network.setEnabled(true)

        for size in [CGSize(width: 390, height: 510), CGSize(width: 336, height: 368)] {
            for section in SettingsPanel.Section.allCases {
                let measured = expectation(description: "Layout \(section.rawValue) at \(size)")
                var frames: [String: CGRect] = [:]
                func measure(_ part: String, _ frame: CGRect) {
                    let firstCompleteMeasurement = frames.count == 2 && frames[part] == nil
                    frames[part] = frame
                    if firstCompleteMeasurement { measured.fulfill() }
                }
                let root = PanelLayout {
                    Text("ClipDesk").onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        measure("header", $0)
                    }
                } content: {
                    SettingsPanel(coordinator: coordinator, shortcut: shortcut, loginItem: login,
                                  directPaste: paste, network: network, tab: section)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            measure("settings", $0)
                        }
                } footer: {
                    PanelActionRow {
                        Button("Keluar dari ClipDesk", systemImage: "power") {}
                        Button("Pengaturan", systemImage: "gearshape") {}
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        measure("footer", $0)
                    }
                }
                let controller = NSHostingController(rootView: root)
                controller.sizingOptions = []
                let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                                      styleMask: .borderless, backing: .buffered, defer: false)
                window.contentViewController = controller
                window.setContentSize(size)
                controller.view.layoutSubtreeIfNeeded()
                wait(for: [measured], timeout: 2)
                withExtendedLifetime(window) {}
                let header = try XCTUnwrap(frames["header"])
                let settings = try XCTUnwrap(frames["settings"])
                let footer = try XCTUnwrap(frames["footer"])
                for frame in [header, settings, footer] {
                    XCTAssertGreaterThanOrEqual(frame.minX, 15)
                    XCTAssertLessThanOrEqual(frame.maxX, size.width - 15)
                }
                XCTAssertEqual(settings.width, size.width - 32, accuracy: 1)
                XCTAssertLessThan(header.maxY, settings.minY)
                XCTAssertLessThan(settings.maxY, footer.minY)
                XCTAssertLessThanOrEqual(footer.maxY, size.height - 15)
            }
        }
    }

    @MainActor
    func testNetworkFooterFitsSmallPopoverInLightAndDark() async throws {
        let suite = "clipdesk.test.network-layout." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let network = NetworkSwitcher(defaults: defaults)
        network.setEnabled(true)
        let size = CGSize(width: 336, height: 368)

        for scenario in 0..<3 {
            network.setMode(scenario == 0 ? .assisted : .simulation)
            if scenario == 2 {
                try network.save(NetworkProfiles(work: .init(ssid: "Fixture Work"),
                                                 general: .init(ssid: "Fixture General")))
                await network.initializeSimulation()
                XCTAssertEqual(network.verifiedMode, .general)
            }
            for scheme in [ColorScheme.light, .dark] {
                let measured = expectation(description: "Network footer bounds")
                var frames: [String: CGRect] = [:]
                func record(_ key: String, _ frame: CGRect) {
                    let completesSample = frames.count == 2 && frames[key] == nil
                    frames[key] = frame
                    if completesSample { measured.fulfill() }
                }
                let root = PanelLayout {
                    Text("ClipDesk")
                } content: {
                    Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        record("clipboard", $0)
                    }
                } footer: {
                    NetworkModeControl(network: network, showSettings: {})
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            record("network", $0)
                        }
                    Button("Pengaturan") {}
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            record("settings", $0)
                        }
                }
                .environment(\.colorScheme, scheme)
                let controller = NSHostingController(rootView: root)
                controller.sizingOptions = []
                let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                                      styleMask: .borderless, backing: .buffered, defer: false)
                window.contentViewController = controller
                window.setContentSize(size)
                controller.view.layoutSubtreeIfNeeded()
                await fulfillment(of: [measured], timeout: 2)
                withExtendedLifetime(window) {}
                let clipboard = try XCTUnwrap(frames["clipboard"])
                let footer = try XCTUnwrap(frames["network"])
                let settings = try XCTUnwrap(frames["settings"])
                XCTAssertGreaterThan(clipboard.height, 190)
                XCTAssertLessThan(clipboard.maxY, footer.minY)
                XCTAssertLessThan(footer.maxY, settings.minY)
                XCTAssertLessThanOrEqual(footer.maxX, size.width - 15)
                XCTAssertLessThanOrEqual(settings.maxY, size.height - 15)
            }
        }
    }

    private struct DeniedPasteBackend: PasteEventBackend {
        let frontmostPID: pid_t? = nil
        let hasPermission = false
        let secureInput = false
        func requestPermission() { XCTFail("Layout must not request permissions") }
        func sendPaste(to pid: pid_t) -> Bool { XCTFail("Layout must not send paste"); return false }
    }

    @MainActor
    func testHotkeyRegistrationAndCleanup() throws {
        var hotkey: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_V),
            UInt32(cmdKey | shiftKey),
            EventHotKeyID(signature: 0x434C4950, id: 1),
            GetApplicationEventTarget(),
            UInt32(kEventHotKeyNoOptions),
            &hotkey
        )
        XCTAssertEqual(status, noErr, "RegisterEventHotKey OSStatus: \(status)")
        let registration = try XCTUnwrap(hotkey)
        XCTAssertEqual(UnregisterEventHotKey(registration), noErr)
    }

    @MainActor
    func testPrivatePasteboardUsesSyntheticFixture() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }

        if #available(macOS 15.4, *) {
            XCTAssertNotEqual(board.accessBehavior, .alwaysDeny)
        }
        let originalChangeCount = board.changeCount
        let fixture = "Fixture ClipDesk 🧪\nBaris kedua"
        board.clearContents()
        XCTAssertTrue(board.setString(fixture, forType: .string))
        XCTAssertNotEqual(board.changeCount, originalChangeCount)
        XCTAssertEqual(board.string(forType: .string), fixture)
    }

    func testDataProtectionKeychainRoundTrip() throws {
        let service = "clipdesk.phase1.keychain-fixture"
        let account = UUID().uuidString
        let keychain = KeychainService(service: service, account: account)
        let keyStore = KeyStore(keychain: keychain)
        let material: KeyMaterial
        do {
            material = try keyStore.load(existingStore: false)
        } catch SecurityFailure.keychainUnavailable(let status) where status == errSecMissingEntitlement {
            throw XCTSkip("Data Protection Keychain requires provisioned app signing (OSStatus \(status)).")
        }
        defer {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecUseDataProtectionKeychain as String: true,
                kSecAttrSynchronizable as String: false
            ]
            XCTAssertEqual(SecItemDelete(query as CFDictionary), errSecSuccess)
        }
        XCTAssertFalse(try keychain.insert(KeyMaterial().encoded))
        let loaded = try keyStore.load(existingStore: true)
        XCTAssertTrue(loaded.encoded == material.encoded, "Keychain returned a different fixture key pair")
    }
}
