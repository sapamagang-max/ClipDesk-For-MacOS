import AppKit
import QuartzCore
import SwiftUI

struct ExpandedWorkspaceView: View {
    let coordinator: AppCoordinator
    let directPaste: DirectPaste
    let proxy: ProxySwitcher
    let openProxySettings: () -> Void
    let closeWindow: () -> Void

    @State private var tab: WorkspaceTab
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(coordinator: AppCoordinator,
         directPaste: DirectPaste,
         proxy: ProxySwitcher,
         initialTab: WorkspaceTab,
         openProxySettings: @escaping () -> Void,
         closeWindow: @escaping () -> Void) {
        self.coordinator = coordinator
        self.directPaste = directPaste
        self.proxy = proxy
        self._tab = State(initialValue: initialTab)
        self.openProxySettings = openProxySettings
        self.closeWindow = closeWindow
    }

    private var availableTabs: [WorkspaceTab] {
        coordinator.consent == .history ? WorkspaceTab.allCases : [.saved, .tasks]
    }

    private var activeTab: WorkspaceTab {
        availableTabs.contains(tab) ? tab : .saved
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "note.text")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(.yellow.opacity(0.55), in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityHidden(true)

                Text("ClipDesk")
                    .font(.headline.weight(.semibold))

                Picker("Workspace", selection: Binding(
                    get: { activeTab },
                    set: { newValue in
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                            tab = newValue
                        }
                    }
                )) {
                    ForEach(availableTabs) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .labelsHidden()
                .frame(maxWidth: 260)
                .disabled(coordinator.workspaceEditorOpen)

                Spacer(minLength: 8)

                if coordinator.security == .ready {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        .help("Penyimpanan terenkripsi siap")
                }

                Button("Pengaturan Mode Kerja", systemImage: "gearshape", action: openProxySettings)
                    .labelStyle(.iconOnly)
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .help("Pengaturan Proxy Switcher")
                    .disabled(coordinator.workspaceEditorOpen)

                Button("Tutup Mode Penuh", systemImage: "arrow.down.right.and.arrow.up.left", action: closeWindow)
                    .labelStyle(.iconOnly)
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .help("Tutup jendela luas (⌘W)")
                    .keyboardShortcut("w", modifiers: .command)
            }

            Divider()

                    if coordinator.workspaceRepository != nil {
                        Group {
                            if activeTab == .tasks {
                                VStack(alignment: .leading, spacing: 8) {
                                    TasksPanel(coordinator: coordinator)
                                        .id(coordinator.workspaceSession)
                                    if proxy.enabled {
                                        HStack {
                                            Spacer()
                                            WorkModeCompactButton(proxy: proxy, openSettings: openProxySettings)
                                        }
                                    }
                                }
                                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.99)))
                            } else {
                                WorkspacePanel(
                                    coordinator: coordinator,
                                    tab: activeTab,
                                    directPaste: directPaste,
                                    proxy: proxy,
                                    isExpanded: true,
                                    openProxySettings: openProxySettings
                                )
                                .id(coordinator.workspaceSession)
                                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.99)))
                            }
                        }
                        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.88), value: activeTab)
                    } else {
                ContentUnavailableView("Penyimpanan belum siap", systemImage: "lock.shield")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.top, 26)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            Color(nsColor: .windowBackgroundColor)
            if !reduceTransparency {
                LinearGradient(colors: [.indigo.opacity(0.08), .clear, .yellow.opacity(0.07)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .tint(.indigo)
        .preferredColorScheme(coordinator.appearance == .system ? nil : coordinator.appearance == .dark ? .dark : .light)
    }
}

@MainActor
final class ExpandedWorkspaceWindowController: NSObject, NSWindowDelegate {
    private let coordinator: AppCoordinator
    private let directPaste: DirectPaste
    private let proxy: ProxySwitcher
    private let openProxySettingsHandler: () -> Void

    private var window: NSWindow?
    private var isClosingAnimated = false
    private var currentTab: WorkspaceTab = .history
    private var restoreFrame: NSRect?
    private var animationGeneration = 0

    init(coordinator: AppCoordinator,
         directPaste: DirectPaste,
         proxy: ProxySwitcher,
         openProxySettings: @escaping () -> Void) {
        self.coordinator = coordinator
        self.directPaste = directPaste
        self.proxy = proxy
        self.openProxySettingsHandler = openProxySettings
        super.init()
    }

    var isVisible: Bool { window?.isVisible == true }

    func show(tab: WorkspaceTab, relativeTo screen: NSScreen?) {
        currentTab = tab
        let win = ensureWindow()
        updateAppearance(win)
        rebuildHosting(in: win)

        animationGeneration += 1
        let wasClosing = isClosingAnimated
        isClosingAnimated = false

        let targetFrame: NSRect
        if let restoreFrame {
            targetFrame = restoreFrame
        } else if win.isVisible {
            targetFrame = win.frame
        } else {
            targetFrame = centeredFrame(for: NSSize(width: 780, height: 540), on: screen ?? NSScreen.main)
        }
        restoreFrame = targetFrame

        coordinator.expandedOpened()
        Task { await proxy.refresh() }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            win.setFrame(targetFrame, display: false)
            win.alphaValue = 1
            win.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate()
            return
        }

        if !win.isVisible && !wasClosing {
            let startFrame = targetFrame.insetBy(dx: 18, dy: 12).offsetBy(dx: 0, dy: -8)
            win.alphaValue = 0
            win.setFrame(startFrame, display: false)
        }

        win.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.26
            context.allowsImplicitAnimation = true
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            win.animator().alphaValue = 1
            win.animator().setFrame(targetFrame, display: true)
        }
    }

    func closeAnimated(completion: (@MainActor () -> Void)? = nil) {
        guard let win = window, win.isVisible, !isClosingAnimated else {
            completion?()
            return
        }
        guard coordinator.allowPanelClose() else { return }

        let currentFrame = win.frame
        restoreFrame = currentFrame
        animationGeneration += 1
        let gen = animationGeneration

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            finishClose(win, restoreTo: currentFrame)
            completion?()
            return
        }

        isClosingAnimated = true
        let exitFrame = currentFrame.insetBy(dx: 14, dy: 10).offsetBy(dx: 0, dy: -6)

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.19
            context.allowsImplicitAnimation = true
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 1.0, 1.0)
            win.animator().alphaValue = 0
            win.animator().setFrame(exitFrame, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.animationGeneration == gen else { return }
                self.finishClose(win, restoreTo: currentFrame)
                completion?()
            }
        })
    }

    func closeImmediately() {
        guard let win = window else { return }
        animationGeneration += 1
        isClosingAnimated = false
        finishClose(win, restoreTo: restoreFrame)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !isClosingAnimated else { return false }
        closeAnimated()
        return false
    }

    private func finishClose(_ win: NSWindow, restoreTo frame: NSRect? = nil) {
        win.orderOut(nil)
        if let frame {
            win.setFrame(frame, display: false)
        }
        win.alphaValue = 1
        isClosingAnimated = false
        coordinator.expandedClosed()
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 540),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "ClipDesk"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 580, height: 420)
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        window = panel
        return panel
    }

    private func rebuildHosting(in win: NSWindow) {
        let view = ExpandedWorkspaceView(
            coordinator: coordinator,
            directPaste: directPaste,
            proxy: proxy,
            initialTab: currentTab,
            openProxySettings: { [weak self] in
                self?.closeAnimated { [weak self] in
                    self?.openProxySettingsHandler()
                }
            },
            closeWindow: { [weak self] in self?.closeAnimated() }
        )
        let controller = NSHostingController(rootView: view)
        win.contentViewController = controller
    }

    private func updateAppearance(_ win: NSWindow) {
        switch coordinator.appearance {
        case .system: win.appearance = nil
        case .light: win.appearance = NSAppearance(named: .aqua)
        case .dark: win.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func centeredFrame(for size: NSSize, on screen: NSScreen?) -> NSRect {
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let width = min(size.width, max(580, visible.width - 40))
        let height = min(size.height, max(420, visible.height - 60))
        return NSRect(
            x: visible.midX - width / 2,
            y: visible.midY - height / 2,
            width: width,
            height: height
        )
    }
}
