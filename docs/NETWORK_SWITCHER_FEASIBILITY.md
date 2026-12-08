# Kelayakan Network Switcher

## Keputusan fase 7A

**GO untuk 7B dengan layanan mock.** Mode terbantu melalui Pengaturan Sistem merupakan jalur awal untuk Mac nyata. Switching otomatis menunggu persetujuan administrator dan bukti bahwa aplikasi bertanda tangan dengan sandbox dapat menjalankan serta memverifikasi operasi yang diizinkan. Otorisasi admin, izin Lokasi, dan kemungkinan pembatasan MDM belum diuji di Mac target. Ketiadaan konfirmasi menghasilkan status Unknown atau tindakan manual.

Audit dilakukan terhadap satu project dengan target ClipDesk dan ClipDeskTests. Host arm64 menjalankan macOS 27.0.1, Xcode 27.2 (27B52) dan SDK macOS 27.2. Project menetapkan target macOS 14.0, Swift 6 dan strict concurrency complete. Runtime macOS 14 belum dicoba pada tahap ini. App memakai Apple Development, Hardened Runtime dan App Sandbox di Debug dan Release. Entitlements saat ini tidak memberikan Location atau akses koneksi keluar.

## Titik integrasi aktual

| Bagian | Lokasi |
|---|---|
| Lifecycle dan sleep/wake | `ClipDesk/App/AppDelegate.swift` dan `AppCoordinator.swift` |
| Popover dan footer | `Features/MenuBar/FoundationPanel.swift`, `FoundationPanel` dan `PanelLayout` |
| Navigasi pengaturan | `Features/Settings/SettingsPanel.swift`, `SettingsPanel.Section` |
| Preferensi dan injection | `AppCoordinator.init(defaults:…)`, `Core/System/AppPreferences.swift` |
| Storage dan kunci | `Core/Persistence/LocalRepository.swift`, `WorkTasks.swift` untuk skema V5, `Core/Security/KeyStore.swift` |
| Tes | `ClipDeskTests/BootstrapTests.swift` untuk lifecycle/geometri dan `Integration` untuk clipboard, persistence dan integrasi sistem |

Path pada tabel relatif terhadap folder `ClipDesk/`, kecuali baris lifecycle dan tes. Audit tidak menemukan logger aplikasi terpusat. Diagnostik awal dapat berupa kode status lokal di Settings. Modul tidak memerlukan migrasi SwiftData maupun akses ke Keychain clipboard.

## API publik dan batas kelayakan

- CoreWLAN menyediakan enumerasi antarmuka, pembacaan SSID dan API asosiasi termasuk enterprise. Header SDK menyatakan SSID memerlukan Location Services dan otorisasi pengguna. Interface tidak boleh diasumsikan bernama en0. Izin SSID atau adanya API asosiasi tidak membuktikan bahwa Wi-Fi terkelola dapat dialihkan dari target sandbox ini. Pertahankan autentikasi enterprise dan profil terkelola di macOS. [CoreWLAN](https://developer.apple.com/documentation/corewlan/cwinterface)
- SystemConfiguration menyediakan pembacaan konfigurasi dan sesi preferensi berotorisasi untuk operasi yang memerlukan hak tambahan. Apple mencantumkan Authorization Services di antara operasi yang tidak kompatibel dengan App Sandbox. Penulisan konfigurasi dari ClipDesk dengan batas saat ini belum memiliki jalur yang terbukti dan tidak menjadi asumsi desain. [SCPreferences](https://developer.apple.com/documentation/systemconfiguration/scpreferences-ft8) · [App Sandbox](https://developer.apple.com/documentation/security/protecting-user-data-with-app-sandbox)
- Network Locations menyediakan alur manual untuk memilih kumpulan pengaturan jaringan. Verifikasi lokasi, asosiasi Wi-Fi dan proxy efektif diperlukan secara terpisah. Lokasi yang berubah saja tidak membuktikan pergantian Wi-Fi. [Network Locations](https://support.apple.com/en-us/105129)
- Network framework dapat memberi informasi jalur lokal seperti jenis interface dan ketersediaan jalur. Sinyal tersebut tidak mengidentifikasi SSID, memvalidasi proxy efektif atau membuktikan konektivitas internet. Mode assisted tidak membutuhkan probe HTTP. [NWPathMonitor](https://developer.apple.com/documentation/network/nwpathmonitor)

PRD utama dan AGENTS membatasi akses jaringan. Membuka halaman resmi macOS dari aksi pengguna tidak memerlukan modul untuk melakukan koneksi sendiri. Pembacaan SSID melalui izin tambahan, perubahan konfigurasi dan uji nyata memerlukan review terpisah. Persetujuan administrator harus mencakup perangkat serta kedua profil. Dokumen sumber SAT belum tersedia di workspace dan tidak dibutuhkan untuk audit arsitektur.

## Baseline terverifikasi

Dengan `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`:

```sh
xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/NetworkAudit -parallel-testing-enabled NO -resultBundlePath .build/NetworkAudit.xcresult test
xcodebuild -scheme ClipDesk -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/AuditRelease build
```

Kedua perintah exit 0. Baseline XCTest mencatat 61 lulus, 0 gagal, 0 dilewati. Pengujian integrasi khusus Network Switcher belum dimulai.
