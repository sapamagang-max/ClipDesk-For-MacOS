import AppKit
import Security
import SwiftUI

struct FoundationPanel: View {
    let coordinator: AppCoordinator
    let shortcut: GlobalShortcut
    let loginItem: LoginItem
    let directPaste: DirectPaste
    let network: NetworkSwitcher
    @State private var settingsTab: SettingsPanel.Section = .general
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var showingSettings = false
    @State private var reviewingConsent = false
    @State private var confirmClear = false
    @State private var tab: WorkspaceTab = .history
    @State private var captureSettings = false

    var body: some View {
        PanelLayout {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "note.text")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .background(.yellow.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("ClipDesk")
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(coordinator.isCapturing ? Color.green : Color.secondary)
                            .frame(width: 5, height: 5)
                            .accessibilityHidden(true)
                        Text(recordingStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if coordinator.security == .ready {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityLabel("Penyimpanan terenkripsi siap")
                        .help("Penyimpanan terenkripsi siap")
                }
            }
        } content: {
            if showingSettings {
                SettingsPanel(coordinator: coordinator, shortcut: shortcut, loginItem: loginItem, directPaste: directPaste, network: network, tab: settingsTab)
            } else if coordinator.security == .ready && coordinator.consent != .undecided && !reviewingConsent {
                controls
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
            if network.enabled && !showingSettings && !coordinator.workspaceEditorOpen {
                NetworkModeControl(network: network) {
                    settingsTab = .network
                    showingSettings = true
                }
            }
            PanelActionRow {
                Button("Keluar dari ClipDesk", systemImage: "power") {
                    NSApplication.shared.terminate(nil)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .help("Keluar dari ClipDesk")
                .keyboardShortcut("q", modifiers: .command)
                Spacer(minLength: 0).frame(maxHeight: 0)
                Button(showingSettings ? "Kembali" : "Pengaturan", systemImage: showingSettings ? "chevron.left" : "gearshape") {
                    settingsTab = .general
                    showingSettings.toggle()
                }
                .labelStyle(.iconOnly)
                .help(showingSettings ? "Kembali" : "Pengaturan")
                .buttonStyle(.bordered)
                .tint(.indigo)
                .keyboardShortcut(",", modifiers: .command)
                .disabled(coordinator.workspaceEditorOpen)
            }
        }
        .background {
            Color(nsColor: .windowBackgroundColor)
            if !reduceTransparency {
                LinearGradient(colors: [.indigo.opacity(0.09), .clear, .yellow.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .tint(.indigo)
        .task(id: network.enabled && network.mode == .simulation) { await network.refresh() }
        .preferredColorScheme(coordinator.appearance == .system ? nil : coordinator.appearance == .dark ? .dark : .light)
        .onChange(of: coordinator.consent) { _, consent in
            if consent != .history && tab == .history { tab = .saved }
        }
        .onAppear { if coordinator.consent != .history && tab == .history { tab = .saved } }
        .confirmationDialog("Hapus seluruh riwayat clipboard?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Hapus riwayat", role: .destructive) { coordinator.deleteHistory(id: nil) }
            Button("Batal", role: .cancel) {}
        }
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
        VStack(alignment: .leading, spacing: 12) {
            let availableTabs: [WorkspaceTab] = coordinator.consent == .history ? WorkspaceTab.allCases : [.saved, .tasks]
            let activeTab = availableTabs.contains(tab) ? tab : .saved
            Picker("Workspace", selection: Binding(get: { activeTab }, set: { tab = $0 })) {
                ForEach(availableTabs) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(coordinator.workspaceEditorOpen)
            if coordinator.consent == .history {
                if tab == .history {
                    DisclosureGroup(coordinator.monitoringReadiness == .ready && !coordinator.isCapturing
                                    ? "Mulai perekaman" : "Kontrol perekaman", isExpanded: $captureSettings) {
                        ScrollView {
                            captureActions
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 6)
                        }
                        .frame(maxHeight: 110)
                        .disabled(coordinator.workspaceEditorOpen)
                    }
                    if let notice = coordinator.historyNotice {
                        Text(historyMessage(notice)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else if activeTab == .saved {
                Button("Tinjau persetujuan riwayat", systemImage: "hand.raised") { reviewingConsent = true }
                    .disabled(coordinator.workspaceEditorOpen)
            }

            if coordinator.workspaceRepository != nil {
                if activeTab == .tasks {
                    TasksPanel(coordinator: coordinator)
                        .id(coordinator.workspaceSession)
                } else {
                    WorkspacePanel(coordinator: coordinator, tab: activeTab, directPaste: directPaste) {
                        confirmClear = true
                    }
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

    private var captureActions: some View {
        VStack(alignment: .leading, spacing: 7) {
            if coordinator.isCapturing {
                Button("Jeda riwayat", systemImage: "pause") { coordinator.setPaused(true) }
                    .buttonStyle(.bordered)
                    .tint(.orange)
            } else if coordinator.isPaused {
                Button(coordinator.automaticCapture ? "Lanjutkan perekaman" : "Siapkan kembali riwayat", systemImage: "play") { coordinator.setPaused(false) }
                    .buttonStyle(.borderedProminent)
            } else if coordinator.monitoringReadiness == .ready {
                Toggle("Simpan gambar", isOn: Binding(get: { coordinator.savesImages },
                                                        set: coordinator.setSavesImages))
            }
            Toggle("Izinkan sumber yang tidak dikenal dan rekam otomatis",
                   isOn: Binding(get: { coordinator.automaticCapture }, set: coordinator.setAutomaticCapture))
            Text("ClipDesk tidak dapat memastikan aplikasi asal. Jika diaktifkan, perekaman dilanjutkan saat ClipDesk dibuka atau Mac aktif kembali, sesuai izin macOS.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack { permissionButton; revokeButton }
                VStack(alignment: .leading) { permissionButton; revokeButton }
            }
        }
    }

    private var permissionButton: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Periksa izin clipboard", systemImage: "checkmark.shield") { coordinator.checkPermission() }
            if coordinator.permission == .requiresUserAction && coordinator.security == .ready {
                Button("Minta izin macOS") { coordinator.requestClipboardPermission() }
            }
        }
    }

    private var revokeButton: some View {
        Button("Cabut persetujuan", systemImage: "hand.raised") {
            coordinator.choose(.collectionsOnly)
        }
        .buttonStyle(.borderless)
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

    private var permissionMessage: LocalizedStringKey {
        switch coordinator.permission {
        case .unchecked: "Izin clipboard macOS belum diperiksa."
        case .requiresUserAction: "Izin clipboard belum dikonfirmasi."
        case .allowed: "macOS mengizinkan akses clipboard."
        case .denied: "macOS menolak akses clipboard. Periksa kembali setelah mengubah izin di Pengaturan Sistem."
        }
    }
}


// Use the viewport AppKit gives the host, independent of the ideal size of any page.
struct PanelLayout<Header: View, Content: View, Footer: View>: View {
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        GeometryReader { viewport in
            let inset = min(16, viewport.size.width / 12, viewport.size.height / 12)
            let width = max(0, viewport.size.width - inset * 2)
            VStack(alignment: .leading, spacing: 12) {
                header()
                Divider()
                content()
                    .frame(width: width)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    .layoutPriority(-1)
                Divider()
                footer()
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
