import AppKit
import Security
import SwiftUI

struct FoundationPanel: View {
    let coordinator: AppCoordinator
    let shortcut: GlobalShortcut
    let loginItem: LoginItem
    let directPaste: DirectPaste
    let proxy: ProxySwitcher
    var openExpanded: (WorkspaceTab) -> Void = { _ in }
    var openSettingsSignal: UUID = UUID()
    var requestedSettingsSection: SettingsPanel.Section = .general

    @State private var settingsTab: SettingsPanel.Section = .general
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingSettings = false
    @State private var reviewingConsent = false
    @State private var tab: WorkspaceTab = .history

    private var activeTab: WorkspaceTab {
        let available: [WorkspaceTab] = coordinator.consent == .history ? WorkspaceTab.allCases : [.saved, .tasks]
        return available.contains(tab) ? tab : .saved
    }

    private var isShowingWorkspace: Bool {
        !showingSettings && coordinator.security == .ready && coordinator.consent != .undecided && !reviewingConsent
    }

    private var showsFooter: Bool {
        if showingSettings { return true }
        if isShowingWorkspace { return activeTab == .tasks && proxy.enabled }
        return true
    }

    var body: some View {
        PanelLayout(showsFooter: showsFooter) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "note.text")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 28, height: 28)
                    .background(.yellow.opacity(0.55), in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("ClipDesk")
                        .font(.headline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 4) {
                        Circle()
                            .fill(coordinator.isCapturing ? Color.green : Color.secondary)
                            .frame(width: 5, height: 5)
                            .accessibilityHidden(true)
                        Text(recordingStatus)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                if coordinator.security == .ready {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityLabel("Penyimpanan terenkripsi siap")
                        .help("Penyimpanan terenkripsi siap")
                }
                if isShowingWorkspace {
                    Button("Mode Penuh", systemImage: "arrow.up.left.and.arrow.down.right") {
                        openExpanded(activeTab)
                    }
                    .labelStyle(.iconOnly)
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .help("Buka jendela luas (⌘E)")
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(coordinator.workspaceEditorOpen)
                }
                Button(showingSettings ? "Kembali" : "Pengaturan",
                       systemImage: showingSettings ? "chevron.left" : "gearshape") {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                        settingsTab = .general
                        showingSettings.toggle()
                    }
                }
                .labelStyle(.iconOnly)
                .controlSize(.small)
                .help(showingSettings ? "Kembali (⌘,)" : "Pengaturan (⌘,)")
                .buttonStyle(.bordered)
                .tint(.indigo)
                .keyboardShortcut(",", modifiers: .command)
                .disabled(coordinator.workspaceEditorOpen)

                Button("Keluar dari ClipDesk", systemImage: "power") {
                    NSApplication.shared.terminate(nil)
                }
                .labelStyle(.iconOnly)
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help("Keluar dari ClipDesk (⌘Q)")
                .keyboardShortcut("q", modifiers: .command)
            }
        } content: {
            if showingSettings {
                SettingsPanel(coordinator: coordinator, shortcut: shortcut, loginItem: loginItem,
                              directPaste: directPaste, proxy: proxy, tab: settingsTab)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .trailing)))
            } else if isShowingWorkspace {
                controls
                    .transition(reduceMotion ? .identity : .opacity)
            } else {
                ScrollView(.vertical) {
                    Group {
                        if coordinator.security == .resetPending || coordinator.resetting {
                            securityStatus
                        } else if coordinator.consent == .undecided || reviewingConsent {
                            onboarding
                        } else {
                            securityStatus
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } footer: {
            if showingSettings {
                HStack {
                    Button("Kembali", systemImage: "chevron.left") {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                            showingSettings = false
                        }
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    Spacer()
                }
            } else if isShowingWorkspace && activeTab == .tasks && proxy.enabled {
                HStack {
                    Spacer()
                    WorkModeCompactButton(proxy: proxy) {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                            settingsTab = .proxy
                            showingSettings = true
                        }
                    }
                }
            } else if !isShowingWorkspace {
                HStack {
                    if reviewingConsent {
                        Button("Kembali", systemImage: "chevron.left") {
                            reviewingConsent = false
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }
                    Spacer()
                    if proxy.enabled {
                        WorkModeCompactButton(proxy: proxy) {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                                settingsTab = .proxy
                                showingSettings = true
                            }
                        }
                    }
                }
            }
        }
        .background {
            Color(nsColor: .windowBackgroundColor)
            if !reduceTransparency {
                LinearGradient(colors: [.indigo.opacity(0.09), .clear, .yellow.opacity(0.08)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .tint(.indigo)
        .preferredColorScheme(coordinator.appearance == .system ? nil : coordinator.appearance == .dark ? .dark : .light)
        .onChange(of: coordinator.consent) { _, consent in
            if consent != .history && tab == .history { tab = .saved }
        }
        .onChange(of: openSettingsSignal) { _, _ in
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                settingsTab = requestedSettingsSection
                showingSettings = true
            }
        }
        .onAppear { if coordinator.consent != .history && tab == .history { tab = .saved } }
    }

    private var onboarding: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Simpan dan temukan kembali salinan yang Anda perlukan.")
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)

            detail("Penyimpanan lokal", icon: "lock.shield",
                   message: "Teks, tautan, tabel, dan gambar disimpan terenkripsi di Mac ini.")
            detail("Privasi clipboard", icon: "hand.raised",
                   message: "Clipboard bisa berisi kata sandi, OTP, atau data kerja. Filter dapat melewatkan sebagian data sensitif.")
            Text("Anda bisa menjeda perekaman dan menghapus riwayat dari panel ini. ClipDesk bisa menerima salinan dari aplikasi meski Anda tidak menekan Command+C.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                Button("Izinkan riwayat", systemImage: "checkmark") {
                    coordinator.choose(.history)
                    tab = .history
                    reviewingConsent = false
                }
                .buttonStyle(.borderedProminent)

                Button("Gunakan koleksi saja", systemImage: "folder") {
                    coordinator.choose(.collectionsOnly)
                    reviewingConsent = false
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            let availableTabs: [WorkspaceTab] = coordinator.consent == .history ? WorkspaceTab.allCases : [.saved, .tasks]
            let currentTab = activeTab
            Picker("Workspace", selection: Binding(get: { currentTab }, set: { newValue in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                    tab = newValue
                }
            })) {
                ForEach(availableTabs) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .labelsHidden()
            .disabled(coordinator.workspaceEditorOpen)

            if currentTab == .history, let notice = coordinator.historyNotice {
                Text(historyMessage(notice))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if coordinator.workspaceRepository != nil {
                if currentTab == .tasks {
                    TasksPanel(coordinator: coordinator)
                        .id(coordinator.workspaceSession)
                } else {
                    WorkspacePanel(
                        coordinator: coordinator,
                        tab: currentTab,
                        directPaste: directPaste,
                        proxy: proxy,
                        isExpanded: false,
                        reviewConsent: { reviewingConsent = true },
                        openProxySettings: {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                                settingsTab = .proxy
                                showingSettings = true
                            }
                        }
                    )
                    .id(coordinator.workspaceSession)
                }
            }
        }
    }

    private var recordingStatus: LocalizedStringKey {
        if coordinator.isCapturing { return "Perekaman aktif" }
        if coordinator.historyNotice == .diskFull { return "Perekaman berhenti · disk penuh" }
        return switch coordinator.monitoringReadiness {
        case .paused: "Perekaman dijeda"
        case .permissionDenied: "Izin clipboard ditolak"
        case .awaitingPermission: "Izin clipboard perlu diperiksa"
        case .sessionInactive: "Sesi macOS tidak aktif"
        case .notConsented: "Riwayat belum diizinkan"
        case .securityUnavailable: "Penyimpanan belum siap"
        case .ready: "Perekaman belum dimulai"
        case .stopped: "Perekaman berhenti"
        }
    }

    private func historyMessage(_ notice: AppCoordinator.HistoryNotice) -> LocalizedStringKey {
        switch notice {
        case .copied: "Disalin ke clipboard."
        case .copyFailed: "Gagal menyalin. Periksa izin dan coba lagi."
        case .full: "Salinan melebihi kapasitas riwayat."
        case .diskFull: "Ruang disk rendah. Perekaman dihentikan."
        case .unavailable: "Riwayat tidak dapat dibuka."
        }
    }

    @ViewBuilder private var securityStatus: some View {
        switch coordinator.security {
        case .unchecked:
            Label("Penyimpanan belum diperiksa", systemImage: "lock")
        case .checking:
            HStack {
                ProgressView().controlSize(.small)
                Text("Memeriksa penyimpanan lokal…")
            }
        case .ready:
            EmptyView()
        case .keychainUnavailable(let status):
            if status == errSecMissingEntitlement {
                storageError("Keychain memerlukan signing",
                             message: "Build ini belum memiliki akses Data Protection Keychain. Periksa provisioning ClipDesk di Xcode. Kode: \(status).")
            } else if status == errSecInteractionNotAllowed {
                storageError("Keychain terkunci atau tidak dapat diakses",
                             message: "Buka sesi Mac, lalu coba lagi. Kode: \(status).")
            } else {
                storageError("Keychain tidak tersedia", message: "Coba lagi penyimpanan. Kode: \(status).")
            }
        case .missingKey:
            storageError("Kunci lama tidak ditemukan",
                         message: "Pulihkan akses ke kunci lama sebelum mencoba lagi. Data penyimpanan dipertahankan.")
        case .storageUnavailable:
            storageError("Penyimpanan tidak dapat dibuka", message: "Periksa ruang disk dan akses penyimpanan.")
        case .corruptData:
            storageError("Integritas penyimpanan gagal diperiksa",
                         message: "Kunci atau isi penyimpanan tidak dapat diverifikasi.")
        case .resetPending:
            detail("Reset belum selesai", icon: "exclamationmark.shield",
                   message: "Buka Pengaturan → Penyimpanan untuk melanjutkan reset.")
        case .resetting:
            ProgressView("Menghapus data lokal…").controlSize(.small)
        }
    }

    private func storageError(_ title: LocalizedStringKey, message: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            detail(title, icon: "exclamationmark.shield", message: message)
            Button("Coba lagi penyimpanan", systemImage: "arrow.clockwise") { coordinator.retryStorage() }
                .buttonStyle(.borderedProminent)
        }
    }

    private func detail(_ title: LocalizedStringKey, icon: String, message: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// Use the viewport AppKit gives the host, independent of the ideal size of any page.
struct PanelLayout<Header: View, Content: View, Footer: View>: View {
    var showsFooter = true
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        GeometryReader { viewport in
            let inset = min(16, viewport.size.width / 12, viewport.size.height / 12)
            let width = max(0, viewport.size.width - inset * 2)
            VStack(alignment: .leading, spacing: 10) {
                header()
                Divider()
                content()
                    .frame(width: width)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    .layoutPriority(-1)
                if showsFooter {
                    Divider()
                    footer()
                }
            }
            .frame(width: width, alignment: .leading)
            .padding(inset)
            .frame(width: viewport.size.width, height: viewport.size.height, alignment: .topLeading)
        }
    }
}

struct PanelActionRow<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8, content: content)
            VStack(alignment: .leading, spacing: 8, content: content)
        }
    }
}
