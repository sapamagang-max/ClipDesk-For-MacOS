# Proxy Switcher ClipDesk

8 Desember 2026 · macOS 27.0.1 · Xcode dan SDK 27.2 · target macOS 14.0.

## Implementasi

Refaktor mengambil temuan dari [audit Network Switcher](NETWORK_SWITCHER_DEBUG_REPORT.md) dan mengganti runtime Simulasi serta Assisted dengan pembacaan native. `ClipDesk.xcodeproj` dan target aplikasi tetap sama. `AppDelegate` membentuk `ProxySwitcher` dengan `SystemProxyReader.read` sebagai pembaca produksi. Tidak ada skrip, Shortcuts, atau mock di jalur ini.

- `ClipDesk/Features/ProxySwitcher/ProxySwitcher.swift` memakai `SCDynamicStoreCopyMultiple` untuk mencari satu layanan primer dari IPv4 dan IPv6. Pembaca mencocokkannya dengan layanan aktif di Network Location saat ini melalui `SCPreferences`, lalu membaca protokol Proxies pada layanan itu. Pembaca mengonfirmasi ulang layanan primer sebelum menerbitkan hasil. Jika konteks tidak diketahui, konfigurasi tidak terbaca, dua layanan primer berbeda, atau flag rusak, UI tidak menyimpulkan OFF.
- `ClipDesk/Features/ProxySwitcher/ProxyViews.swift` menampilkan status aktual di panel utama dan Settings existing. Status HTTP/HTTPS disertai tombol Atur… yang membuka pengaturan Proxy Switcher. Settings menawarkan baca ulang dan akses ke Pengaturan Sistem untuk perubahan manual.
- Saat panel dibuka, aplikasi membaca ulang jika modul aktif. Hasil kedaluwarsa dibatalkan saat panel ditutup, modul dimatikan, atau sesi tidur. Setelah perubahan manual, pemeriksaan mendatang membaca konfigurasi baru. Pembacaan ini memeriksa flag layanan, tanpa menyimpulkan aturan per aplikasi, jangkauan proxy, atau efek PAC/VPN.
- Preferensi lama `networkSwitcher.enabled` dipakai sebagai default visibilitas jika pengaturan baru belum ada. Nilai lama dan profil lokal tidak dihapus. App Sandbox, signing, izin, dan fitur clipboard memakai konfigurasi yang sudah ada.

## Kelayakan penulisan dan keputusan otorisasi (ADR 0009)

Spike pada MacBook target (`K24Y8VJ2X8`, macOS 27.0.1) mengonfirmasi bahwa `Authorization Services` tidak tersedia di App Sandbox dan kombinasi `Main App: Sandboxed | Job: Unsandboxed` pada `SMAppService.daemon` tidak didukung Apple (*Launch Constraints*). Atas persetujuan pemilik untuk aplikasi pribadi lokal, build melepas `com.apple.security.app-sandbox` sambil mempertahankan Hardened Runtime, profil provisioning `com.syaifullohrohmat.clipdesk`, serta Data Protection Keychain (`kSecUseDataProtectionKeychain`, terverifikasi `errSecSuccess` di spike lokal maupun uji Keychain sebelum layar terkunci).

- `SystemProxyBackend` di `ClipDesk/Features/ProxySwitcher/ProxySwitcher.swift` memakai jalur ganda: bila `ClipDeskProxyHelper` (`SMAppService.daemon` yang dibundel di `Contents/MacOS/ClipDeskProxyHelper` & `Contents/Library/LaunchDaemons/com.syaifullohrohmat.clipdesk.proxyhelper.plist`) berstatus `.enabled`, transaksi dikirim lewat XPC (`NSXPCConnection` dengan validasi code-signing `com.syaifullohrohmat.clipdesk` / `K24Y8VJ2X8`) tanpa meminta sidik jari lagi; bila belum aktif atau XPC tidak tersedia, fallback otomatis memakai `AuthorizationCreate` + `AuthorizationCopyRights` (`system.services.systemconfiguration.network`) + `SCPreferencesCreateWithAuthorization`.
- `WiFiContext.swift` membaca status `CLLocationManager` dan `CWWiFiClient` secara opt-in (hanya meminta izin Lokasi saat pengguna menekan tombol *Izinkan Deteksi Wi-Fi*) serta memantau perubahan SSID/path ringan saat modul aktif untuk mendeteksi kesesuaian `SAT_WIFI` (pengingat di panel dan tooltip menu bar).
- `ProxyViews.swift` menambahkan pengingat mismatch `SAT_WIFI`, editor server & port proxy opsional (`DisclosureGroup`), jumlah pengecualian (`ExceptionsList`) yang dipertahankan, serta panel aktivasi/status **Mode Tanpa Sidik Jari Berulang** (`SMAppService.daemon`).
- Sebelum mengaktifkan (`ON`), `ProxySwitcher` memeriksa bahwa host & port HTTP dan HTTPS sudah terisi (`ProxyEndpoint.isComplete`). Transaksi hanya mengubah `HTTPEnable` dan `HTTPSEnable`, mempertahankan seluruh kunci lain (host, port, autentikasi, pengecualian, PAC, DNS, TCP/IP), lalu `SCPreferencesCommitChanges` dan `SCPreferencesApplyChanges`.
- Penutupan popover ketika dialog Touch ID/kata sandi (`SecurityAgent`) mengambil fokus tidak membatalkan transaksi tulis yang sedang berjalan (`ProxySwitcher.invalidate(reason: .panelClosed)`). Suspend/sleep, logout/matikan modul, dan membuka Pengaturan Sistem membuang sesi otorisasi dari memori.
- Jika commit/apply/verifikasi baca ulang gagal, transaksi hanya melakukan rollback bersyarat bila lokasi, layanan, dan flag saat ini masih cocok dengan target tulis dan belum diubah manual oleh pengguna; jika tidak aman, status beralih ke `.recoveryRequired`.
- [LegacySandboxMigration](../../ClipDesk/Core/Persistence/LegacySandboxMigration.swift) menyalin satu kali store terenkripsi dan preferensi `clipdesk.*`/`networkSwitcher.*`/`proxySwitcher.*` dari kontainer sandbox lama ke `~/Library/Application Support/ClipDesk/Store` tanpa menghapus salinan kontainer lama.

## Verifikasi tahap tulis, helper, dan `SAT_WIFI`

| Pemeriksaan | Hasil |
|---|---|
| Suite Debug (`ProxyHelperWiFi3.xcresult`) | **76 dari 76 XCTest lulus, 0 gagal, 0 dilewati**, termasuk kedua tes Data Protection Keychain nyata, `RepositoryTests`, layout popover `336×368`, migrasi kontainer, patch endpoint/flag, guard rollback, evaluasi mismatch `SAT_WIFI`, dan registrasi helper mock. |
| Produk Release & Helper | Build Release ARM64 lulus. `ClipDesk.app` memuat `Contents/MacOS/ClipDeskProxyHelper` (dengan `Info.plist` tertanam, `Identifier=com.syaifullohrohmat.clipdesk.proxyhelper`) dan `Contents/Library/LaunchDaemons/com.syaifullohrohmat.clipdesk.proxyhelper.plist`. `codesign --verify --strict --deep --verbose=2` valid. `NSLocationUsageDescription` & `NSLocationWhenInUseUsageDescription` tercantum di `Info.plist`. |
| Uji langsung di Mac nyata | Dialog Touch ID & pergantian flag proxy HTTP/HTTPS sudah dikonfirmasi berjalan oleh pemilik pada sesi sebelumnya; aktivasi 1x `ClipDeskProxyHelper` di Pengaturan Sistem (termasuk dari `/Applications/ClipDesk.app`), izin Lokasi nyata, dan uji `SAT_WIFI` di kantor masih menunggu verifikasi interaktif. |

Perintah pengujian dan build.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO -resultBundlePath .build/ProxyHelperWiFi3.xcresult test
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' build
codesign --verify --strict --deep --verbose=2 .build/ProxyWriteDerivedData/Build/Products/Release/ClipDesk.app
```
