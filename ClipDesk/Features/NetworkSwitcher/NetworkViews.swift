import SwiftUI

struct NetworkModeControl: View {
    let network: NetworkSwitcher
    let showSettings: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shortcutOpenFailed = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi")
                .foregroundStyle(.tint)
                .frame(width: 22)
                .accessibilityHidden(true)
            if network.mode == .assisted {
                Toggle(isOn: Binding(get: { network.workSelected }, set: { on in
                    guard !network.actions.isEmpty else { showSettings(); return }
                    shortcutOpenFailed = !network.runMode(on ? .work : .personal)
                })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Mode Kerja").font(.callout.weight(.semibold))
                        Text(network.actions.isEmpty ? "Atur dua pintasan" :
                             network.requestedAction == nil ? "Wi-Fi belum diverifikasi" :
                             "Permintaan " + (network.workSelected ? "ON" : "OFF") + " · belum diverifikasi")
                            .font(.caption2).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(network.busy)
                .help("ON meminta Kerja, OFF meminta Santai. Periksa koneksi setelah menjalankan pintasan.")
                Button("Pengaturan jaringan", systemImage: "slider.horizontal.3", action: showSettings)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Panduan Wi-Fi dan status proxy")
            } else if network.busy {
                networkLabel(network.activity.rawValue)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if reduceMotion {
                    Image(systemName: "hourglass").accessibilityHidden(true)
                } else {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                }
            } else if let mode = network.verifiedMode {
                Toggle(isOn: Binding(get: { network.verifiedMode == .work }, set: { work in
                    Task { await network.select(work ? .work : .general) }
                })) {
                    networkLabel("Simulasi · " + mode.title)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel("Mode Kerja, simulasi")
                .accessibilityHint("Profil simulasi terverifikasi: " + mode.title)
            } else {
                Button(action: showSettings) {
                    HStack {
                        networkLabel(status)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Buka pengaturan Network Switcher")
            }
            if let issue = network.issue, network.verifiedMode != nil, !network.busy {
                Button("Detail jaringan", systemImage: "exclamationmark.circle", action: showSettings)
                    .labelStyle(.iconOnly)
                    .help(issue.message)
                    .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        .alert("Pintasan tidak terbuka", isPresented: $shortcutOpenFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Periksa nama pintasan di Network Switcher.")
        }
    }

    private var status: String {
        if network.activity == .recoveryRequired { return "Simulasi · Perlu pemulihan" }
        if (try? network.profiles.validated()) == nil { return "Simulasi · Atur profil" }
        return "Simulasi · Belum terverifikasi"
    }

    private func networkLabel(_ status: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(network.mode == .assisted ? "Jaringan" : "Mode Kerja").font(.callout.weight(.medium))
            Text(status).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct NetworkSettingsView: View {
    let network: NetworkSwitcher
    @State private var draft = NetworkProfiles()
    @State private var message: String?
    @State private var assistedError = false
    @State private var work = ""
    @State private var personal = ""
    @State private var feedback = ""
    @State private var shortcutName = ""
    @State private var shortcutMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Aktifkan Network Switcher", isOn: Binding(
                get: { network.enabled }, set: network.setEnabled
            ))
            .disabled(network.busy)
            if network.enabled {
                Picker("Cara penggunaan", selection: Binding(get: { network.mode }, set: network.setMode)) {
                    ForEach(NetworkSwitcher.Mode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(network.busy)

                if network.mode == .assisted {
                    assisted
                } else {
                    simulation
                }
            }
        }
        .onAppear {
            draft = network.profiles
            work = network.actions["work"] ?? ""
            personal = network.actions["personal"] ?? ""
            shortcutName = network.approvedShortcutName
        }
        .onChange(of: draft) { _, _ in message = nil }
    }

    private var assisted: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Pintasan per mode").font(.headline)
            Text("ON = Kerja, OFF = Santai. Menyimpan nama tidak membuat pintasan. Buat dan uji keduanya di Shortcuts terlebih dahulu. Kerja harus menyambung ke Wi-Fi kantor dan mengaktifkan proxy HTTP serta HTTPS. Santai harus memastikan Wi-Fi pribadi tersambung sebelum mematikan kedua proxy.").font(.caption).fixedSize(horizontal: false, vertical: true)
            TextField("Nama pintasan Kerja", text: $work)
            TextField("Nama pintasan Santai", text: $personal)
            Button("Simpan kedua mode") {
                feedback = network.saveActions(work: work, personal: personal)
                    ? (network.actions.isEmpty ? "Mode dilepas." : "Nama tersimpan. Koneksi belum diverifikasi.")
                    : "Gunakan dua nama berbeda atau kosongkan keduanya."
            }
            if !feedback.isEmpty { Text(feedback).font(.caption) }
            Divider()
            Text("Di Pengaturan Sistem, buka Wi-Fi untuk memilih jaringan. Untuk proxy, buka Wi-Fi → Detail → Proksi. Jika Anda memakai Network Location, pilih lokasinya di Jaringan.")
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Button("Buka Pengaturan Sistem", systemImage: "gearshape") {
                assistedError = !network.openAssistedSettings()
            }
            .disabled(network.busy)
            if assistedError {
                Text("Buka Pengaturan Sistem dari menu Apple.").font(.caption)
            }

            Divider()
            DisclosureGroup("Pintasan jaringan satu klik") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Hubungkan pintasan macOS yang sudah Anda miliki dan diizinkan untuk kedua jaringan. ClipDesk mengirim permintaan menjalankan pintasan.")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    TextField("Nama pintasan di Shortcuts", text: $shortcutName)
                    Button("Simpan pintasan") {
                        if network.saveApprovedShortcutName(shortcutName) {
                            shortcutName = network.approvedShortcutName
                            shortcutMessage = shortcutName.isEmpty ? "Pintasan dilepas." : "Pintasan tersimpan."
                        } else {
                            shortcutMessage = "Gunakan nama pintasan yang valid."
                        }
                    }
                    .disabled(network.busy || shortcutName == network.approvedShortcutName)
                    Button("Jalankan pintasan tunggal") {
                        shortcutMessage = network.runApprovedShortcut() ? "Permintaan dikirim." : "Pintasan tidak terbuka."
                    }.disabled(network.approvedShortcutName.isEmpty || network.busy)
                    if let shortcutMessage { Text(shortcutMessage).font(.caption) }
                }
                .padding(.top, 6)
            }
            Divider()
            Label("Status Wi-Fi dan Mode Kerja belum terverifikasi", systemImage: "wifi")
                .font(.callout)
            Button("Periksa status proxy sistem", systemImage: "arrow.clockwise") {
                Task { await network.checkProxyStatus() }
            }
            .disabled(network.busy)
            if network.readingProxyStatus {
                Text("Membaca konfigurasi proxy…").font(.caption)
            } else if let status = network.proxyStatus, let time = network.proxyCheckedAt {
                LabeledContent("HTTP", value: label(status.http))
                LabeledContent("HTTPS", value: label(status.https))
                LabeledContent("PAC", value: label(status.automaticConfiguration))
                LabeledContent("Deteksi otomatis", value: label(status.autoDiscovery))
                Text("Diperiksa " + time.formatted(date: .omitted, time: .shortened) + " · flag global macOS")
                    .font(.caption).foregroundStyle(.secondary)
            } else if network.proxyCheckedAt != nil {
                Text("Status proxy tidak tersedia. Periksa di Pengaturan Sistem.")
                    .font(.caption)
            }
        }
    }

    private func label(_ flag: Bool?) -> String {
        guard let flag else { return "Tidak diketahui" }
        return flag ? "Aktif" : "Nonaktif"
    }

    private var simulation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Gunakan profil uji. Perpindahan dalam simulasi hanya mengubah status di ClipDesk.")
                .font(.caption).foregroundStyle(.secondary)
            simulationStatus
            DisclosureGroup("Profil kerja") {
                profile(draft: $draft.work).padding(.top, 6)
            }
            DisclosureGroup("Profil umum") {
                profile(draft: $draft.general).padding(.top, 6)
            }
            Button("Simpan profil simulasi", systemImage: "checkmark") {
                do {
                    try network.save(draft)
                    draft = network.profiles
                    message = "Profil simulasi tersimpan."
                } catch let issue as NetworkIssue {
                    message = issue.message
                } catch {
                    message = "Profil simulasi gagal disimpan."
                }
            }
            .disabled(network.busy || draft == network.profiles)
            if let message {
                Text(message).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var simulationStatus: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                if network.busy {
                    Text(network.activity.rawValue).font(.callout)
                } else if network.activity == .recoveryRequired {
                    Label("Pemulihan diperlukan", systemImage: "exclamationmark.circle")
                } else if let mode = network.verifiedMode {
                    Label("Simulasi terverifikasi · " + mode.title, systemImage: "checkmark.circle")
                } else {
                    Label("Simulasi belum terverifikasi", systemImage: "wifi.slash")
                }
                if let issue = network.issue { Text(issue.message).font(.caption) }
                if network.activity == .idle && network.verifiedMode == nil {
                    if draft != network.profiles || (try? network.profiles.validated()) == nil {
                        Text("Isi dan simpan kedua profil untuk memulai.").font(.caption)
                    } else {
                        Button("Mulai dari profil Umum") { Task { await network.initializeSimulation() } }
                            .buttonStyle(.borderedProminent)
                    }
                }
                if network.hasBackup {
                    Button("Pulihkan backup simulasi") { Task { await network.restoreBackup() } }
                        .disabled(network.busy)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func profile(draft: Binding<NetworkProfileDraft>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("SSID", text: draft.ssid)
            proxy("HTTP Proxy", draft: draft.http)
            proxy("HTTPS Proxy", draft: draft.https)
        }
        .disabled(network.busy)
    }

    private func proxy(_ title: String, draft: Binding<NetworkProxyDraft>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle(title, isOn: draft.enabled)
            if draft.wrappedValue.enabled {
                HStack {
                    TextField("Hostname", text: draft.host).accessibilityLabel("Hostname \(title)")
                    TextField("Port", text: draft.port).accessibilityLabel("Port \(title)").frame(width: 65)
                }
            }
        }
    }
}
