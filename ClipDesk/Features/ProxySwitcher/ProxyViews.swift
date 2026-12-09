import SwiftUI

struct WorkModeCompactButton: View {
    let proxy: ProxySwitcher
    let openSettings: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            if proxy.canToggleWorkMode {
                if !proxy.isWorkModeActive && !proxy.hasCompleteWorkEndpoints {
                    openSettings()
                } else {
                    Task { await proxy.setWorkMode(!proxy.isWorkModeActive) }
                }
            } else {
                openSettings()
            }
        } label: {
            Group {
                if proxy.isBusy {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: symbolName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(foregroundColor)
                        .symbolEffect(.bounce, value: proxy.isWorkModeActive && !reduceMotion)
                }
            }
            .frame(width: 24, height: 20)
            .background(backgroundTint, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(borderTint, lineWidth: proxy.isWorkModeActive ? 1 : 0.5)
            }
            .shadow(color: proxy.isWorkModeActive && !reduceMotion ? glowColor : .clear, radius: 5, y: 0)
        }
        .buttonStyle(.plain)
        .controlSize(.small)
        .disabled(proxy.isBusy)
        .help(tooltipText)
        .accessibilityLabel(tooltipText)
        .contextMenu {
            Button("Pengaturan Mode Kerja…", systemImage: "slider.horizontal.3", action: openSettings)
            Button("Periksa ulang status", systemImage: "arrow.clockwise") {
                Task { await proxy.refresh() }
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78), value: proxy.status)
    }

    private var symbolName: String {
        if proxy.status == .recoveryRequired || proxy.status == .error {
            return "exclamationmark.triangle"
        }
        return proxy.isWorkModeActive ? "cup.and.saucer.fill" : "cup.and.saucer"
    }

    private var foregroundColor: Color {
        if proxy.officeWiFiStatus.hasMismatchWarning || proxy.status == .mixed || proxy.status == .permissionRequired {
            return .orange
        }
        if proxy.status == .recoveryRequired || proxy.status == .error {
            return .red
        }
        return proxy.isWorkModeActive ? .green : .secondary
    }

    private var backgroundTint: Color {
        if proxy.officeWiFiStatus.hasMismatchWarning {
            return Color.orange.opacity(0.18)
        }
        return proxy.isWorkModeActive ? Color.green.opacity(0.18) : Color.secondary.opacity(0.12)
    }

    private var borderTint: Color {
        if proxy.officeWiFiStatus.hasMismatchWarning {
            return Color.orange.opacity(0.55)
        }
        return proxy.isWorkModeActive ? Color.green.opacity(0.55) : Color.secondary.opacity(0.25)
    }

    private var glowColor: Color {
        proxy.officeWiFiStatus.hasMismatchWarning ? Color.orange.opacity(0.35) : Color.green.opacity(0.35)
    }

    private var tooltipText: String {
        if let notice = proxy.notice {
            return "Mode Kerja: \(notice.message)"
        }
        switch proxy.officeWiFiStatus {
        case .alignedOffice(let ssid):
            return "Mode Kerja aktif (\(ssid) · HTTP & HTTPS)"
        case .officeWithoutProxy(let ssid):
            return "Terhubung ke \(ssid) tetapi proxy masih nonaktif — klik untuk aktifkan"
        case .externalWithProxy(let ssid):
            return "Di luar \(proxy.officeSSID) (\(ssid)) tetapi proxy masih aktif — klik untuk matikan"
        case .externalNormal(let ssid):
            return "Mode Kerja nonaktif (\(ssid)) — klik untuk aktifkan"
        case .disconnected, .unavailable:
            if proxy.isWorkModeActive {
                return "Mode Kerja aktif (HTTP & HTTPS) — klik untuk matikan"
            }
            if !proxy.hasCompleteWorkEndpoints && proxy.status == .disabled {
                return "Server/port proxy belum diisi — klik untuk mengatur"
            }
            return "Mode Kerja: \(proxy.status.message)"
        }
    }
}

struct ProxyStatusRow: View {
    let proxy: ProxySwitcher
    let showSettings: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: iconName)
                .foregroundStyle(iconColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Mode Kerja").font(.callout.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(subtitleColor)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if proxy.isBusy {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            } else if proxy.canToggleWorkMode {
                Toggle("Mode Kerja", isOn: Binding(
                    get: { proxy.isWorkModeActive },
                    set: { value in Task { await proxy.setWorkMode(value) } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel("Mode Kerja HTTP dan HTTPS proxy")

                Button("Pengaturan Proxy Switcher", systemImage: "slider.horizontal.3", action: showSettings)
                    .labelStyle(.iconOnly)
                    .controlSize(.small)
                    .help("Pengaturan Proxy Switcher")
            } else {
                Button("Atur…", systemImage: "slider.horizontal.3", action: showSettings)
                    .controlSize(.small)
                    .accessibilityLabel("Buka pengaturan Proxy Switcher")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private var iconName: String {
        switch proxy.status {
        case .enabled:
            return proxy.officeWiFiStatus.hasMismatchWarning
                ? "exclamationmark.triangle"
                : "cup.and.saucer.fill"
        case .recoveryRequired, .error:
            return "exclamationmark.triangle"
        case .permissionRequired:
            return "lock"
        default:
            return proxy.officeWiFiStatus.hasMismatchWarning ? "wifi.exclamationmark" : "cup.and.saucer"
        }
    }

    private var iconColor: Color {
        switch proxy.status {
        case .enabled:
            return proxy.officeWiFiStatus.hasMismatchWarning ? .orange : .green
        case .mixed, .permissionRequired:
            return .orange
        case .recoveryRequired, .error:
            return .red
        default:
            return proxy.officeWiFiStatus.hasMismatchWarning ? .orange : .accentColor
        }
    }

    private var subtitleColor: AnyShapeStyle {
        if proxy.notice != nil || proxy.officeWiFiStatus.hasMismatchWarning {
            return AnyShapeStyle(.orange)
        }
        return AnyShapeStyle(.secondary)
    }

    private var subtitle: String {
        if let notice = proxy.notice {
            switch notice {
            case .authorizationCancelled: return "Otorisasi dibatalkan"
            case .endpointsIncomplete: return "Server/port proxy belum diisi"
            case .changedExternally: return "Jaringan berubah · \(proxy.status.message)"
            case .writeFailedReverted: return "Gagal · konfigurasi dikembalikan"
            case .recoveryRequired: return "Perlu periksa Pengaturan Sistem"
            case .writeUnavailable: return "Tidak tersedia saat ini"
            }
        }
        switch proxy.officeWiFiStatus {
        case .alignedOffice(let ssid):
            return "\(ssid) · HTTP & HTTPS aktif"
        case .officeWithoutProxy(let ssid):
            return "Tersambung ke \(ssid) · Proxy nonaktif"
        case .externalWithProxy(let ssid):
            return "Di luar \(proxy.officeSSID) (\(ssid)) · Proxy aktif"
        case .externalNormal(let ssid):
            return "\(ssid) · \(proxy.status.message)"
        case .disconnected, .unavailable:
            if let serviceName = proxy.serviceName,
               proxy.status == .enabled || proxy.status == .disabled || proxy.status == .mixed {
                return "\(serviceName) · \(proxy.status.message)"
            }
            return proxy.status.message
        }
    }
}

struct ProxySettingsView: View {
    let proxy: ProxySwitcher
    @State private var settingsOpenFailed = false
    @State private var officeSSIDDraft = ""
    @State private var editingEndpoints = false
    @State private var httpHostDraft = ""
    @State private var httpPortDraft = ""
    @State private var httpsHostDraft = ""
    @State private var httpsPortDraft = ""
    @State private var endpointSaveError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Tampilkan Mode Kerja di panel utama", isOn: Binding(
                get: { proxy.enabled },
                set: proxy.setEnabled
            ))

            if proxy.enabled {
                statusCard
                actionControls

                if let notice = proxy.notice {
                    Label(notice.message, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !proxy.hasCompleteWorkEndpoints && proxy.status != .unknown && proxy.status != .updating {
                    Label("Isi server dan port proxy HTTP/HTTPS satu kali di bawah atau di Pengaturan Sistem agar Mode Kerja dapat diaktifkan.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                endpointEditorSection
                officeWiFiSection
                helperSection
            }

            Button("Buka Pengaturan Jaringan", systemImage: "gearshape") {
                settingsOpenFailed = !proxy.openProxySettings()
            }
            Text("ClipDesk hanya mengubah centang Web Proxy (HTTP) dan Secure Web Proxy (HTTPS) pada layanan aktif, tanpa mengubah autentikasi, DNS, atau pengecualian.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if settingsOpenFailed {
                Text("Buka Pengaturan Sistem dari menu Apple.").font(.caption)
            }
        }
        .onAppear {
            officeSSIDDraft = proxy.officeSSID
            syncEndpointDrafts()
            proxy.refreshHelperStatus()
        }
        .onChange(of: proxy.httpEndpoint) { _, _ in syncEndpointDrafts() }
        .onChange(of: proxy.httpsEndpoint) { _, _ in syncEndpointDrafts() }
        .task(id: proxy.enabled) { await proxy.refresh() }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(proxy.status.message, systemImage: "network")
                .font(.subheadline.weight(.medium))
            if let serviceName = proxy.serviceName {
                Text("Layanan aktif: \(serviceName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let wifiSummary {
                Text(wifiSummary)
                    .font(.caption)
                    .foregroundStyle(proxy.officeWiFiStatus.hasMismatchWarning ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            endpointRow(title: "Web Proxy (HTTP)", endpoint: proxy.httpEndpoint)
            endpointRow(title: "Secure Web Proxy (HTTPS)", endpoint: proxy.httpsEndpoint)
            if proxy.exceptionsCount > 0 {
                Text("Pengecualian (Bypass): \(proxy.exceptionsCount) entri dipertahankan")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private var actionControls: some View {
        PanelActionRow {
            if proxy.status == .mixed {
                Button("Aktifkan keduanya", systemImage: "checkmark.circle") {
                    Task { await proxy.setWorkMode(true) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(proxy.isBusy || !proxy.canToggleWorkMode)

                Button("Matikan keduanya", systemImage: "xmark.circle") {
                    Task { await proxy.setWorkMode(false) }
                }
                .buttonStyle(.bordered)
                .disabled(proxy.isBusy || !proxy.canToggleWorkMode)
            } else {
                Button(proxy.isWorkModeActive ? "Matikan Mode Kerja" : "Aktifkan Mode Kerja",
                       systemImage: proxy.isWorkModeActive ? "power" : "bolt.fill") {
                    Task { await proxy.setWorkMode(!proxy.isWorkModeActive) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(proxy.isBusy || !proxy.canToggleWorkMode)
            }

            Button("Periksa ulang", systemImage: "arrow.clockwise") {
                Task { await proxy.refresh() }
            }
            .disabled(proxy.isBusy)
        }
    }

    private var endpointEditorSection: some View {
        DisclosureGroup("Ubah server & port proxy", isExpanded: $editingEndpoints) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    TextField("Host HTTP", text: $httpHostDraft)
                        .textFieldStyle(.roundedBorder)
                    TextField("Port", text: $httpPortDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 68)
                }
                HStack(spacing: 6) {
                    TextField("Host HTTPS", text: $httpsHostDraft)
                        .textFieldStyle(.roundedBorder)
                    TextField("Port", text: $httpsPortDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 68)
                }
                PanelActionRow {
                    Button("Simpan endpoint", systemImage: "checkmark") {
                        saveEndpointDrafts()
                    }
                    .buttonStyle(.bordered)
                    .disabled(proxy.isBusy)

                    Button("Samakan HTTPS") {
                        httpsHostDraft = httpHostDraft
                        httpsPortDraft = httpPortDraft
                    }
                    .buttonStyle(.borderless)
                }
                if let endpointSaveError {
                    Text(endpointSaveError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 6)
        }
    }

    private var officeWiFiSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Wi-Fi Kantor").font(.subheadline.weight(.semibold))
            HStack(spacing: 6) {
                TextField("Nama Wi-Fi (SSID)", text: $officeSSIDDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { proxy.setOfficeSSID(officeSSIDDraft) }
                Button("Simpan") {
                    proxy.setOfficeSSID(officeSSIDDraft)
                    officeSSIDDraft = proxy.officeSSID
                }
                .disabled(officeSSIDDraft.trimmingCharacters(in: .whitespacesAndNewlines) == proxy.officeSSID)
            }

            switch proxy.wifiSnapshot.authorization {
            case .notDetermined:
                PanelActionRow {
                    Button("Izinkan Deteksi Wi-Fi", systemImage: "location") {
                        Task { await proxy.requestWiFiLocationPermission() }
                    }
                    .buttonStyle(.bordered)
                }
                Text("Izin Lokasi macOS diperlukan hanya untuk membaca nama Wi-Fi aktif (\(proxy.officeSSID)) agar ClipDesk bisa memberi pengingat.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .denied, .restricted:
                Text("Izin Lokasi dinonaktifkan. Aktifkan di Pengaturan Sistem → Privasi & Keamanan → Layanan Lokasi bila ingin deteksi \(proxy.officeSSID).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .authorized:
                PanelActionRow {
                    Button("Cek sambungan \(proxy.officeSSID)", systemImage: "wifi") {
                        Task { await proxy.connectToOfficeWiFi() }
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let wifiConnectMessage = proxy.wifiConnectMessage {
                Text(wifiConnectMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private var helperSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Mode Tanpa Sidik Jari Berulang").font(.subheadline.weight(.semibold))
            switch proxy.helperStatus {
            case .enabled:
                Label("Helper latar belakang aktif (1-klik tanpa sidik jari).", systemImage: "checkmark.shield")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
                PanelActionRow {
                    Button("Nonaktifkan Helper") { proxy.disableBackgroundHelper() }
                    Button("Cek Status") { proxy.refreshHelperStatus() }
                }
            case .requiresApproval:
                Label("Menunggu persetujuan di Pengaturan Sistem → Umum → Item Masuk & Ekstensi.", systemImage: "exclamationmark.shield")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                PanelActionRow {
                    Button("Buka Pengaturan Sistem") { proxy.openLoginItemsSettings() }
                        .buttonStyle(.borderedProminent)
                    Button("Periksa Lagi") { proxy.refreshHelperStatus() }
                }
            case .notRegistered, .unavailable:
                Text("Saat ini otorisasi memakai Touch ID per sesi. Untuk berpindah tanpa sidik jari berulang, aktifkan helper latar belakang (perlu 1x persetujuan admin & disarankan menyimpan ClipDesk.app di /Applications).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                PanelActionRow {
                    Button("Aktifkan Helper (1x Persetujuan)", systemImage: "lock.open") {
                        proxy.enableBackgroundHelper()
                    }
                    .buttonStyle(.bordered)
                }
            }
            if let helperMessage = proxy.helperMessage {
                Text(helperMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private var wifiSummary: String? {
        switch proxy.officeWiFiStatus {
        case .alignedOffice(let ssid):
            "Wi-Fi: \(ssid) · sesuai Mode Kerja"
        case .officeWithoutProxy(let ssid):
            "Wi-Fi: \(ssid) · pengingat: proxy kantor masih nonaktif"
        case .externalWithProxy(let ssid):
            "Wi-Fi: \(ssid) · pengingat: di luar \(proxy.officeSSID) namun proxy aktif"
        case .externalNormal(let ssid):
            "Wi-Fi: \(ssid) · bukan \(proxy.officeSSID)"
        case .disconnected:
            "Wi-Fi: tidak tersambung"
        case .unavailable:
            proxy.wifiSnapshot.authorization == .authorized ? nil : "Wi-Fi: deteksi SSID menunggu izin Lokasi"
        }
    }

    private func syncEndpointDrafts() {
        if let http = proxy.httpEndpoint {
            httpHostDraft = http.host
            httpPortDraft = String(http.port)
        }
        if let https = proxy.httpsEndpoint {
            httpsHostDraft = https.host
            httpsPortDraft = String(https.port)
        }
    }

    private func saveEndpointDrafts() {
        endpointSaveError = nil
        guard let httpPort = Int(httpPortDraft.trimmingCharacters(in: .whitespacesAndNewlines)),
              let httpsPort = Int(httpsPortDraft.trimmingCharacters(in: .whitespacesAndNewlines)),
              !httpHostDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !httpsHostDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (1...65535).contains(httpPort), (1...65535).contains(httpsPort) else {
            endpointSaveError = "Host tidak boleh kosong dan port harus 1–65535."
            return
        }
        Task {
            let saved = await proxy.updateEndpoints(
                httpHost: httpHostDraft, httpPort: httpPort,
                httpsHost: httpsHostDraft, httpsPort: httpsPort
            )
            if saved { editingEndpoints = false }
        }
    }

    private func endpointRow(title: String, endpoint: ProxyEndpoint?) -> some View {
        HStack(spacing: 4) {
            Text("\(title):")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(endpoint?.displayText ?? "Belum diatur")
                .font(.caption.monospaced())
                .foregroundStyle(endpoint == nil ? .secondary : .primary)
        }
    }
}
