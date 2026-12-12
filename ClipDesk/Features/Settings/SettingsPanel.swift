import AppKit
import SwiftUI

struct SettingsPanel: View {
    var coordinator: AppCoordinator
    var shortcut: GlobalShortcut
    var loginItem: LoginItem
    var directPaste: DirectPaste
    var proxy: ProxySwitcher

    @State var tab: Section = .general
    @State private var retention = HistoryPreferences()
    @State private var shortcutDraft = ShortcutBinding.standard
    @State private var applications: [Application] = []
    @State private var selectedApplication: String?
    @State private var action: Task<Void, Never>?
    @State private var message: String?
    @State private var pendingRemoval: Int?
    @State private var confirmClear = false
    @State private var confirmReset = false
    @State private var confirmHeuristics = false

    enum Section: String, Identifiable, CaseIterable {
        case general = "Umum"
        case privacy = "Privasi"
        case storage = "Penyimpanan"
        case shortcuts = "Shortcut"
        case about = "Tentang"
        case proxy = "Proxy Switcher"
        var icon: String {
            switch self {
            case .general: "slider.horizontal.3"
            case .privacy: "hand.raised"
            case .storage: "internaldrive"
            case .shortcuts: "keyboard"
            case .about: "info.circle"
            case .proxy: "wifi"
            }
        }
        var id: Self { self }
    }

    private struct Application: Identifiable {
        let id: String
        let name: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ForEach(Section.allCases) { section in
                    Button {
                        tab = section
                    } label: {
                        Label(section.rawValue, systemImage: section.icon)
                            .labelStyle(.iconOnly)
                            .frame(maxWidth: .infinity, minHeight: 26)
                            .background(tab == section ? Color.indigo.opacity(0.22) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help(section.rawValue)
                    .accessibilityAddTraits(tab == section ? .isSelected : [])
                }
            }
            Text(tab.rawValue).font(.headline)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    switch tab {
                    case .general: general
                    case .privacy: privacy
                    case .storage: storage
                    case .shortcuts: shortcuts
                    case .about: about
                    case .proxy: ProxySettingsView(proxy: proxy)
                    }
                    if let message {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 3)
                .padding(.trailing, 3)
            }
            .id(tab)
            .frame(maxHeight: .infinity)
        }
        .onAppear {
            retention = coordinator.historyPreferences
            shortcutDraft = shortcut.binding
            loginItem.refresh()
            directPaste.refreshPermission()
            refreshApplications()
            if coordinator.security == .resetPending { tab = .storage }
        }
        .onDisappear { action?.cancel() }
        .onChange(of: tab) { _, value in
            message = nil
            if value == .general { loginItem.refresh() }
            if value == .privacy { refreshApplications() }
        }
        .confirmationDialog("Terapkan batas riwayat?", isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
        ), titleVisibility: .visible, presenting: pendingRemoval) { count in
            Button("Terapkan", role: count > 0 ? .destructive : nil) {
                let preferences = retention
                perform("Batas riwayat diperbarui.") {
                    try await coordinator.applyHistoryPreferences(preferences, expectedCount: count)
                }
            }
            Button("Batal", role: .cancel) {}
        } message: { count in
            Text(count > 0 ? "\(count) item riwayat akan dihapus. Koleksi tetap tersimpan." : "Belum ada item yang perlu dihapus.")
        }
        .confirmationDialog("Hapus seluruh riwayat?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Hapus riwayat", role: .destructive) { coordinator.deleteHistory(id: nil) }
            Button("Batal", role: .cancel) {}
        } message: {
            Text("Item koleksi tetap tersimpan.")
        }
        .alert("Hapus semua data ClipDesk?", isPresented: $confirmReset) {
            Button("Hapus permanen", role: .destructive) { coordinator.clearAllConfirmed() }
            Button("Batal", role: .cancel) {}
        } message: {
            Text("Riwayat, folder, koleksi, template, tugas, dan kunci enkripsi akan dihapus. Persetujuan perekaman akan kembali nonaktif.")
        }
        .alert("Matikan filter kata sandi, OTP, dan token?", isPresented: $confirmHeuristics) {
            Button("Matikan filter", role: .destructive) { coordinator.setSensitiveHeuristics(false) }
            Button("Biarkan aktif", role: .cancel) {}
        } message: {
            Text("Data sensitif bisa ikut tersimpan. Marker terlindungi dan penolakan macOS tetap berlaku.")
        }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Tampilan", selection: Binding(get: { coordinator.appearance }, set: coordinator.setAppearance)) {
                Text("Ikuti sistem").tag(AppAppearance.system)
                Text("Terang").tag(AppAppearance.light)
                Text("Gelap").tag(AppAppearance.dark)
            }
            Toggle("Tutup panel setelah salin", isOn: Binding(get: { coordinator.closeAfterCopy },
                                                              set: coordinator.setCloseAfterCopy))
            Toggle("Paste langsung saat memilih item", isOn: Binding(
                get: { directPaste.isEnabled }, set: directPaste.setEnabled
            ))
            .disabled(!directPaste.hasPermission && !directPaste.isEnabled)
            if !directPaste.hasPermission {
                PanelActionRow {
                    Button("Minta izin Aksesibilitas", systemImage: "lock") { directPaste.requestPermission() }
                        .buttonStyle(.borderedProminent)
                    Button("Periksa izin", systemImage: "arrow.clockwise") { directPaste.refreshPermission() }
                }
                Text("Izin diperlukan untuk mengirim ⌘V. Setelah memberi izin di Pengaturan Sistem, periksa lagi.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Simpan gambar", isOn: Binding(get: { coordinator.savesImages }, set: coordinator.setSavesImages))
                .disabled(coordinator.isCapturing)
            if coordinator.isCapturing {
                Text("Jeda perekaman terlebih dahulu untuk mengubah penyimpanan gambar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Text("Jalankan saat login").font(.headline)
            Text(loginDescription).foregroundStyle(.secondary)
            if loginItem.operationFailed {
                Text("macOS tidak dapat mengubah registrasi. Periksa status di Pengaturan Sistem.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            PanelActionRow {
                if loginItem.status == .enabled || loginItem.status == .needsApproval {
                    Button("Nonaktifkan") { loginItem.setEnabled(false) }
                } else {
                    Button("Aktifkan") { loginItem.setEnabled(true) }
                }
                Button("Item Login macOS") { loginItem.openSettings() }
                Button("Periksa ulang") { loginItem.refresh() }
            }
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(coordinator.consent == .history ? "Persetujuan riwayat aktif" : "Riwayat nonaktif").font(.headline)
            if coordinator.consent == .history {
                PanelActionRow {
                    Menu("Jeda riwayat") {
                        Button("15 menit") { coordinator.setPause(minutes: 15) }
                        Button("1 jam") { coordinator.setPause(minutes: 60) }
                        Button("Sampai dilanjutkan") { coordinator.setPaused(true) }
                    }
                    if coordinator.isPaused {
                        Button("Akhiri jeda") { coordinator.setPaused(false) }
                    }
                    Button("Cabut persetujuan") { coordinator.choose(.collectionsOnly) }
                }
                if case .until(let date) = coordinator.pause {
                    Text("Dijeda hingga \(date.formatted(date: .omitted, time: .shortened)).").font(.caption)
                }
                Button("Periksa izin clipboard") { coordinator.checkPermission() }
                if coordinator.permission == .denied {
                    Text("Akses clipboard ditolak. Ubah izin ClipDesk melalui Pengaturan Sistem, lalu periksa lagi.")
                        .font(.caption)
                }
            }
            Toggle("Filter data sensitif", isOn: Binding(get: { coordinator.sensitiveHeuristics }, set: { enabled in
                if enabled { coordinator.setSensitiveHeuristics(true) } else { confirmHeuristics = true }
            }))
            Divider()
            Text("Aplikasi yang dikecualikan").font(.headline)
            Text("Passwords dan Keychain Access selalu dikecualikan. Buka aplikasi lain agar dapat dipilih.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Aplikasi berjalan", selection: $selectedApplication) {
                Text("Pilih aplikasi").tag(String?.none)
                ForEach(applications) { app in Text(app.name).tag(String?.some(app.id)) }
            }
            .pickerStyle(.menu)
            .help(applications.first(where: { $0.id == selectedApplication })?.name ?? "Pilih aplikasi")
            PanelActionRow {
                Button("Kecualikan") {
                    guard let selectedApplication else { return }
                    changeExclusion(selectedApplication, excluded: true)
                }
                .disabled(selectedApplication == nil || coordinator.security != .ready || action != nil)
                Button("Muat ulang daftar") { refreshApplications() }
            }
            ForEach(coordinator.excludedApplications.sorted(), id: \.self) { id in
                HStack {
                    Text(applications.first(where: { $0.id == id })?.name ?? id)
                        .lineLimit(1)
                    Spacer()
                    Button("Hapus pengecualian", systemImage: "minus.circle") { changeExclusion(id, excluded: false) }
                        .labelStyle(.iconOnly)
                        .disabled(action != nil)
                }
            }
        }
    }

    private var storage: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Retensi riwayat", selection: $retention.days) {
                ForEach(HistoryPreferences.dayOptions, id: \.self) { Text("\($0) hari").tag($0) }
            }
            Picker("Jumlah maksimum", selection: $retention.count) {
                ForEach(HistoryPreferences.countOptions, id: \.self) { Text("\($0) item").tag($0) }
            }
            Picker("Kuota riwayat", selection: $retention.quotaMiB) {
                ForEach(HistoryPreferences.quotaOptions, id: \.self) { Text("\($0) MiB").tag($0) }
            }
            Text("Koleksi memiliki kuota terpisah 1 GiB. Kuota logis berbeda dari penggunaan fisik disk.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Tinjau perubahan", systemImage: "checkmark") {
                let desired = retention
                perform { pendingRemoval = try await coordinator.historyRemovalCount(for: desired) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(retention == coordinator.historyPreferences || coordinator.security != .ready || action != nil)
            Divider()
            Button(role: .destructive) { confirmClear = true } label: {
                Label("Hapus riwayat…", systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .disabled(coordinator.security != .ready)
            Button(role: .destructive) { confirmReset = true } label: {
                Label(coordinator.security == .resetPending ? "Lanjutkan reset data…" : "Hapus semua data…",
                      systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .disabled(coordinator.resetting || coordinator.workspaceHasUnsavedChanges)
            if coordinator.resetting {
                ProgressView("Menghapus data lokal…").controlSize(.small)
            } else if coordinator.security == .resetPending {
                Text("Reset belum selesai. Ulangi untuk menghapus sisa data dan kunci. Perekaman dihentikan.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Shortcut global", isOn: Binding(get: { shortcut.enabled }, set: { value in
                shortcut.configure(shortcut.binding, enabled: value)
            }))
            PanelActionRow {
                Picker("Modifier", selection: Binding(get: { shortcutDraft.modifiers }, set: { value in
                    shortcutDraft = ShortcutBinding(keyCode: shortcutDraft.keyCode, modifiers: value)
                })) {
                    ForEach(ShortcutBinding.masks, id: \.value) { Text($0.name).tag($0.value) }
                }
                Picker("Tombol", selection: Binding(get: { shortcutDraft.keyCode }, set: { value in
                    shortcutDraft = ShortcutBinding(keyCode: value, modifiers: shortcutDraft.modifiers)
                })) {
                    ForEach(ShortcutBinding.choices, id: \.code) { Text($0.name).tag($0.code) }
                }
            }
            Button("Terapkan shortcut", systemImage: "checkmark") {
                shortcut.configure(shortcutDraft, enabled: shortcut.enabled)
            }
            .buttonStyle(.borderedProminent)
            if let failure = shortcut.failure {
                switch failure {
                case .invalid:
                    Text("Kombinasi tidak valid.")
                case .registration(let status):
                    Text("Shortcut tidak dapat didaftarkan (\(status)). Ikon menu bar tetap bisa digunakan.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(shortcut.active ? "Aktif: \(shortcut.binding.label)" : "Shortcut belum aktif.")
                .foregroundStyle(.secondary)
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ClipDesk").font(.headline)
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text("Versi \(version)").foregroundStyle(.secondary)
            }
            Text("Riwayat dan koleksi clipboard lokal untuk macOS.")
            Text("Bahasa panel: Indonesia.").foregroundStyle(.secondary)
        }
    }

    private var loginDescription: String {
        switch loginItem.status {
        case .enabled: "Terdaftar dan aktif."
        case .disabled: "Tidak terdaftar."
        case .needsApproval: "Menunggu persetujuan di Item Login macOS."
        case .unavailable: "Layanan login tidak ditemukan oleh macOS."
        }
    }

    private func refreshApplications() {
        var seen: Set<String> = []
        applications = NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
                  let name = app.localizedName, seen.insert(id).inserted else { return nil }
            return Application(id: id, name: name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func changeExclusion(_ identifier: String, excluded: Bool) {
        perform("Pengecualian diperbarui. Mulai ulang sesi capture untuk memakai kebijakan baru.") {
            try await coordinator.setExcludedApplication(identifier, excluded: excluded)
        }
    }

    private func perform(_ success: String? = nil, _ operation: @escaping @MainActor () async throws -> Void) {
        guard action == nil else { return }
        message = nil
        action = Task {
            defer { action = nil }
            do {
                try await operation()
                if !Task.isCancelled { message = success }
            } catch {
                if !Task.isCancelled { message = "Perubahan gagal atau riwayat berubah. Periksa penyimpanan dan tinjau ulang." }
            }
        }
    }
}
