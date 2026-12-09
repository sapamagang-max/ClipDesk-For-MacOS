# Audit Network Switcher ClipDesk

8 Desember 2026 · Baseline `9bb9b6c` · macOS 27.0.1 · Xcode dan SDK 27.2 · target macOS 14.0.

## Akar penyebab

1. **Belum ada service yang mengalihkan jaringan aktual.** Debug dan Release memakai wiring yang sama. `ClipDesk/App/AppDelegate.swift:12–18` membentuk `NetworkSwitcher` tanpa argumen `service`. Default di `ClipDesk/Features/NetworkSwitcher/NetworkSwitcher.swift:171–179` adalah `MockNetworkService()`. Implementasi di baris 103–123 hanya membaca dan mengganti snapshot di memori. Binary Release memuat metadata tipe mock dan referensi ke `SCDynamicStoreCopyProxies`. Audit source tidak menemukan implementasi asosiasi Wi-Fi atau penulisan proxy. Ini sesuai pemisahan Assisted dan Simulasi yang tercatat di progres lama.
2. **Di Assisted, sakelar meminta macOS membuka URL Shortcuts.** Nama yang disimpan hanya diperiksa formatnya. Pada gambar sebelumnya, Shortcuts melaporkan pintasan tujuan tidak ditemukan. Itu konsisten dengan `saveActions` (220–232) dan `launch` (250–263). `NSWorkspace.open` dapat menerima URL sementara eksekusi pintasan gagal. ClipDesk tidak menerima hasil eksekusi atau membaca konfigurasi setelah handoff. [Apple NSWorkspace.open](https://developer.apple.com/documentation/appkit/nsworkspace/open(_:)) · [Panduan URL Shortcuts](https://support.apple.com/en-ie/guide/shortcuts-mac/apd624386f42/mac)
3. **Sakelar Assisted mencampur permintaan dengan status aktual.** `NetworkViews.swift:15–31` membaca `workSelected`. Satu respons buka-URL yang positif langsung menyalakan atau mematikan sakelar. Teks kecil menandai permintaan belum terverifikasi, tetapi posisi sakelar masih terlihat seperti mode aktif. Ketika snapshot proxy tersedia, dua flag global yang aktif juga cukup untuk menyalakan sakelar pada SSID apa pun. Pengujian menunjukkan keduanya dapat terjadi saat `verifiedMode == nil`.
4. **Pembatas izin berpengaruh pada rancangan service baru.** Pada jalur sekarang, ClipDesk tidak mencoba operasi tersebut, sehingga belum ada kegagalan CoreWLAN atau penulisan proxy aktual yang dapat dikaitkan dengan insiden. Release terverifikasi bertanda tangan dengan App Sandbox aktif, tanpa entitlement Location atau deskripsi penggunaan Lokasi. Menambahkan service harus dimulai dengan pemeriksaan kompatibilitas dan otorisasi resmi macOS.

### Potongan kode

`ClipDesk/App/AppDelegate.swift:12–18` dan `ClipDesk/Features/NetworkSwitcher/NetworkSwitcher.swift:171–174` memilih layanan secara implisit.

```swift
private lazy var network = NetworkSwitcher(defaults: .standard, openSystemSettings: {
    // Resolusi dan pembukaan Pengaturan Sistem.
}, readProxyStatus: AssistedProxyStatus.read, openShortcutURL: { NSWorkspace.shared.open($0) })

init(defaults: UserDefaults, service: any NetworkSimulationService = MockNetworkService(),
     /* pembuka dan pembaca sistem */)
```

`ClipDesk/Features/NetworkSwitcher/NetworkSwitcher.swift:215–217,241–243` mengubah tampilan setelah handoff.

```swift
var workSelected: Bool {
    if let requestedAction { return requestedAction == .work }
    return proxyStatus?.http == true && proxyStatus?.https == true
}

// Di runMode, setelah nama yang disimpan ditemukan.
guard launch(name) else { return false }
requestedAction = target
return true
```

`ClipDesk/Features/NetworkSwitcher/NetworkSwitcher.swift:363–380` menerima hasil simulasi ketika profil dan revisinya cocok. Pada kegagalan, kode memulai rollback atau meratakan error asing menjadi `.unavailable`.

```swift
let receipt = try await service.switchProfile(target, expected: before)
recovery = (before, receipt)
// Verifikasi mensyaratkan result == receipt && result.profile == target.
// Jika verifikasi gagal, panggil rollBack(before, expected: receipt).
// Di catch terluar:
issue = error as? NetworkIssue ?? .unavailable
```

## Peta source yang diaudit

| Area | File dan baris | Implementasi aktual |
|---|---|---|
| Coordinator dan ViewModel | `ClipDesk/Features/NetworkSwitcher/NetworkSwitcher.swift:128–188`, `ClipDesk/App/AppDelegate.swift:12–18,183–188` | `NetworkSwitcher` adalah coordinator sekaligus model `@Observable` di main actor. Lifecycle AppDelegate membatalkan snapshot proxy saat sleep atau sesi tidak aktif. |
| Model dan input profil | `NetworkSwitcher.swift:14–75,304–313` | Profil memuat SSID serta HTTP/HTTPS. Validasi dan penyimpanan profil ini dipakai oleh Simulasi. |
| WiFi Service dan Network Location | `NetworkSwitcher.swift:93–123,235–270`, `NetworkViews.swift:139–157` | Mock mengelola snapshot. Assisted mendelegasikan ke Shortcuts atau membuka Pengaturan Sistem. Tidak ada kelas WiFi service aktual, pembaca SSID, atau service Network Location. |
| Proxy Service | `NetworkSwitcher.swift:272–282,418–443` | `AssistedProxyStatus.read` membaca flag global HTTP, HTTPS, PAC dan deteksi otomatis. Tidak ada perubahan konfigurasi atau verifikasi per layanan. |
| Pengaturan dan sakelar | `ClipDesk/Features/MenuBar/FoundationPanel.swift:72–77`, `ClipDesk/Features/Settings/SettingsPanel.swift:75`, `NetworkViews.swift:15–65,112–149,187–204` | Footer hanya muncul saat modul aktif dan layar utama tersedia. Assisted dan Simulasi menggunakan jalur sakelar berbeda. |
| Sandbox, signing dan izin | `ClipDesk/ClipDesk.entitlements:5–6`, `ClipDesk/ClipDeskRelease.entitlements:5–8`, `ClipDesk.xcodeproj/project.pbxproj:318–355` | Debug dan Release bertanda tangan dengan Sandbox. Tidak ada deklarasi Location, pembacaan status Core Location atau permintaan izin Lokasi. |
| Backup dan rollback | `NetworkSwitcher.swift:68–74,93–123,331–414` | Snapshot dan tanda terima revisi ada di memori. Restore bersyarat menjaga perubahan eksternal. Assisted tidak punya transaksi atau rollback. |

Nama pendek `NetworkSwitcher.swift` dan `NetworkViews.swift` di laporan merujuk ke direktori `ClipDesk/Features/NetworkSwitcher/`. Nomor baris memakai source setelah penambahan diagnostik.

## Expected vs actual

| Pemeriksaan | Expected | Actual dan bukti |
|---|---|---|
| 1. Release | Jalur produksi tersambung ke service aktual yang diizinkan. | Release memuat `MockNetworkService` sebagai service default Simulasi. Assisted mendelegasikan eksekusi ke luar ClipDesk. |
| 2. Toggle | ON meminta profil Kerja, OFF profil Santai. Status aktif mengikuti hasil verifikasi. | Tanpa pasangan nama, sakelar membuka pengaturan ClipDesk. Dengan nama, sakelar membuka URL. Di Simulasi, sakelar menjalankan transaksi mock. `NetworkViews.swift:15–31,44–54`. |
| 3. Dependency injection | Service produksi eksplisit dengan kemampuan yang jelas. | AppDelegate menginjeksi pembuka URL dan pembaca proxy saja. `AppDelegate.swift:12–18`. |
| 4. Assisted Mode | Mode aktif terlihat jelas di pengaturan dan diagnosa. | Default adalah Assisted dan pilihan terakhir dipersistenkan. Tangkapan layar insiden menunjukkan jalur Assisted. Nilai preferensi sesi sekarang belum terkonfirmasi. `NetworkSwitcher.swift:182,191–195`. |
| 5. SSID aktual | SSID aktif diverifikasi terhadap target. | Tidak ada panggilan CoreWLAN atau pembaca SSID. Perbandingan SSID yang ada memakai data mock. |
| 6. Location Services | Ketersediaan, persetujuan pengguna, dan SSID yang tidak tersedia ditangani terpisah. | Produk Release tidak punya entitlement Location atau `NSLocationUsageDescription`. Status Location Services global dan keputusan TCC aktual tidak diperiksa. Header SDK `CWInterface.h:103–108` mensyaratkan Location Services aktif dan otorisasi untuk pembacaan SSID. [Location entitlement](https://developer.apple.com/documentation/BundleResources/Entitlements/com.apple.security.personal-information.location) · [Core Location](https://developer.apple.com/documentation/CoreLocation/requesting-authorization-to-use-location-services) |
| 7. Sandbox | Tiap API kompatibel dengan Sandbox dan kebijakan perangkat. | Sandbox aktif. Apple mendukung CoreWLAN melalui interface yang diperoleh dari `CWWiFiClient`, tetapi Authorization Services tidak didukung dari App Sandbox. Dukungan CoreWLAN tidak membuktikan asosiasi di Mac target. [CoreWLAN](https://developer.apple.com/documentation/corewlan/cwinterface?language=objc) · [Authorization Services](https://developer.apple.com/documentation/security/authorization-services?language=objc) |
| 8. Wi-Fi Enterprise | macOS menangani 802.1X melalui konfigurasi yang sah. | CoreWLAN menyediakan asosiasi enterprise resmi dengan `SecIdentity` atau username/password sesuai profil. Panggilannya blocking dan dapat meminta administrator. ClipDesk belum memanggilnya. Penggunaan ulang konfigurasi 802.1X yang ada belum dibuktikan. [CoreWLAN Enterprise](https://developer.apple.com/documentation/corewlan/cwinterface/associate%28toenterprisenetwork%3Aidentity%3Ausername%3Apassword%3A%29) |
| 9. Otorisasi proxy | Hak mutasi diuji untuk konfigurasi dan layanan target. | ClipDesk hanya membaca. API preferensi SystemConfiguration mendukung sesi berotorisasi untuk operasi dengan hak tambahan. Belum ada bukti kebijakan admin yang berlaku untuk mutasi proxy pada Mac ini. [SCPreferencesCreateWithAuthorization](https://developer.apple.com/documentation/systemconfiguration/scpreferencescreatewithauthorization%28_%3A_%3A_%3A_%3A%29) |
| 10. Network Location | Dua lokasi tersedia jika rancangan bergantung pada lokasi terpisah. | `networksetup -listlocations` melaporkan satu lokasi pada host audit. Nama tidak direkam. Status enrollment MDM lokal dilaporkan `No`. Kebijakan organisasi dan kondisi Mac lain belum terverifikasi. [Network Locations](https://support.apple.com/en-us/105129) |
| 11. Error macOS | Kegagalan diteruskan sesuai tahap, domain, dan kode. | Assisted hanya mendapat Bool dari pembukaan URL dan nilai opsional untuk baca proxy. Lima error fixture yang berbeda menjadi `.unavailable`. Domain dan kode fixture kini terlihat di log lokal. |
| 12. UI dan keberhasilan | Status aktif baru muncul setelah konfirmasi SSID serta proxy terverifikasi. | Simulasi memakai snapshot terverifikasi dan label Simulasi. Assisted tetap belum terverifikasi, tetapi sakelar berubah setelah buka URL atau ketika kedua flag global aktif. `NetworkSwitcher.swift:215–217,272–287`. |
| 13. Asinkron, race dan timeout | Satu operasi aktif, hasil lama dibuang, waktu tunggu terbatas. | Simulasi menolak operasi bersamaan dengan guard activity. Pembacaan proxy membuang hasil lama memakai generation. Pemanggilan service simulasi tidak memiliki deadline. Assisted dapat mengirim dua permintaan berurutan sebelum yang pertama selesai karena handoff tidak membuat status sibuk. `NetworkSwitcher.swift:189,198–202,232–283,331–380`. |
| 14. Rollback | Hanya pulihkan perubahan yang masih dimiliki transaksi ketika verifikasi gagal. | Simulasi yang terverifikasi kembali tanpa restore. Jika pembacaan verifikasi gagal setelah write, simulator segera mencoba rollback dengan tanda terima revisi. Perubahan eksternal dapat menggagalkan restore dan memicu `.recoveryRequired`. Mekanisme ini tidak dapat menjelaskan perpindahan nyata di Assisted. `NetworkSwitcher.swift:120–123,363–409`. |

## Diagnostik dan bukti pengujian

Ditambahkan Unified Logging lokal dengan subsystem `ClipDesk`, kategori `NetworkSwitcher`. Log mencatat identitas implementasi, mode, tanda cocoknya SSID mock, tingkat pengetahuan SSID/izin/Network Location di Assisted, flag proxy yang tersedia, handoff, tahap dan kode error, verifikasi, serta alasan rollback. Domain error diberi privacy `.private`. Nama pintasan dan URL, SSID mentah, hostname/port proxy, kredensial, token, dan konten clipboard tidak dicatat. Tidak ada pembacaan tambahan untuk memperoleh informasi jaringan. Untuk Assisted, `operationResult=unknown` berarti OS tidak melaporkan hasil perpindahan melalui API yang digunakan.

Cuplikan Unified Log dari XCTest dengan fixture sintetis. Kode 1 sampai 5 milik fixture. Kode tersebut bukan kode kegagalan CoreWLAN atau macOS.

```text
Assisted handoff urlOpened=false operationResult=unknown verification=unavailable
Assisted handoff urlOpened=true operationResult=unknown verification=unavailable
Simulation stage=Mengalihkan simulasi domain=ClipDesk.NetworkFixture code=1
Simulation stage=Mengalihkan simulasi domain=ClipDesk.NetworkFixture code=2
Simulation stage=Mengalihkan simulasi domain=ClipDesk.NetworkFixture code=3
Simulation stage=Mengalihkan simulasi domain=ClipDesk.NetworkFixture code=4
Simulation stage=Mengalihkan simulasi domain=ClipDesk.NetworkFixture code=5
Simulation stage=Memverifikasi domain=ClipDesk.NetworkIssue code=6
Simulation rollback reason=verificationFailed
Simulation rollback verification=matched
Simulation stage=Memulihkan domain=ClipDesk.NetworkIssue code=5
```

| Skenario | Fixture dan hasil |
|---|---|
| Switching berhasil | `SystemIntegrationTests.swift:404`. Mock menyimpan profil Kerja dan membaca ulang profil yang sama. Memilihnya lagi tidak mengganti revisi. |
| Wi-Fi tidak ditemukan, autentikasi, izin, proxy gagal, timeout | `SystemIntegrationTests.swift:499`. Kode 1–5 berturut-turut. Injector gagal secara atomik. Seluruh error menjadi `.unavailable`, profil lama utuh, dan UI-model tidak menganggap target terverifikasi. Ini menguji reaksi terhadap error timeout yang diberikan service. |
| Operasi menggantung | `SystemIntegrationTests.swift:525`. Fixture menahan switch. Model tetap sibuk, menolak pemilihan ulang dan upaya menonaktifkan modul, lalu melanjutkan setelah fixture dilepas. Audit source mengonfirmasi belum ada timeout internal. |
| Rollback dan perubahan manual | `SystemIntegrationTests.swift:444,468`. Verifikasi gagal memulihkan snapshot lama jika revisi cocok. Perubahan eksternal saat verifikasi menghalangi restore. Perubahan sebelum switch menyebabkan `.changed` tanpa menimpa profil eksternal. |
| Tampilan Assisted | `SystemIntegrationTests.swift:718` memeriksa nilai aktual yang dipakai binding SwiftUI. Ketika URL diterima, `workSelected=true` dan `verifiedMode=nil`. Membaca dua flag proxy aktif kemudian juga menghasilkan posisi ON tanpa verifikasi SSID. `BootstrapTests.swift:143` menguji geometri dan tema footer. |
| Hasil kedaluwarsa | `SystemIntegrationTests.swift:618`. Sleep membatalkan hasil pembacaan proxy yang masih berjalan. |

### Build dan batas verifikasi

- Baseline `xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` lulus 68 tes. Setelah diagnostik, perintah yang sama lulus 71 tes, tanpa gagal atau skip. Pengulangan memperbaiki assertion fixture yang semula menghitung write sebelum barrier dibuka.
- `xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release -destination 'platform=macOS,arch=arm64' build` berhasil. `lipo -archs` menunjukkan x86_64 dan arm64. `codesign --verify --strict` lulus dengan akses ke trust store host. Pemeriksaan awal dari sandbox eksekusi mengembalikan `CSSMERR_TP_NOT_TRUSTED`. Semua build memakai `-derivedDataPath .build/NetworkDebugAudit/DerivedData`.
- Artefak lokal ada di `.build/NetworkDebugAudit/`, termasuk `Baseline.xcresult`, `DiagnosticsRetry.xcresult`, `diagnostics-retry.log`, dan `release.log`.
- Status binding dan tata letak diuji dengan fixture. Verifikasi UI terhadap SSID aktif, on-device macOS 14, autentikasi enterprise asli, otorisasi proxy, dan durasi rollback aktual masih terbuka. Tidak ada mutasi Wi-Fi, proxy atau lokasi, pembukaan pintasan nyata, atau pembacaan clipboard pribadi saat audit.

## Rekomendasi dan rencana implementasi

1. **Perbaiki kejujuran UI Assisted.** Pisahkan permintaan, status belum diketahui, hasil gagal, dan profil terverifikasi. Bersihkan permintaan pada invalidasi sesi dan pergantian mode. Tampilkan nama yang belum diisi sebagai masalah konfigurasi. Jika satu-satunya sinyal sekadar URL terbuka, tampilkan handoff sebagai permintaan tanpa mengubah indikator profil aktif. Ini dapat dikerjakan tanpa entitlement baru.
2. **Uji kelayakan OS dengan persetujuan terpisah.** Pada mesin uji yang sesuai kebijakan, buktikan pembacaan SSID dengan izin Lokasi yang disetujui, lalu evaluasi asosiasi enterprise dan kebijakan proxy untuk layanan yang tepat. Jangan mengandalkan sebuah Network Location untuk sekaligus memilih SSID. Jika kemampuan terotorisasi belum terbukti, pertahankan jalur pengaturan macOS.
3. **Rancang transaksi aktual setelah kelayakan terbukti.** Pakai service eksplisit, satu operasi aktif, error bertipe per tahap, dan verifikasi SSID serta proxy efektif pada layanan yang sama. Atur tenggat dan perilaku backend saat terlambat. Menerima timeout saja tidak menghentikan operasi OS. Tangani kemungkinan hasil terlambat sebelum membolehkan retry. Bandingkan keadaan aktual dengan snapshot transaksi sebelum restorasi. Mode Santai harus memverifikasi jaringan tujuan sebelum menonaktifkan proxy.
4. **Uji regresi dan perangkat.** Tambahkan fixture untuk kegagalan parsial, hasil terlambat, perubahan manual ketika verifikasi, dan pemulihan yang ditolak. Lalu uji dengan pasangan jaringan yang disetujui serta tanda tangan produksi. Kriteria selesai adalah verifikasi sistem bagi ON dan OFF disertai UI yang menunjukkan tahap dan kegagalan secara akurat.

| Risiko | Pengendalian |
|---|---|
| Koneksi terputus atau konfigurasi parsial | Back up hanya bidang terkait, verifikasi per tahap, dan sediakan pemulihan resmi macOS. |
| Profil kantor, proxy wajib atau sertifikat 802.1X terdampak | Pertahankan kebijakan organisasi dan konfigurasi yang dikelola. Jangan salin kredensial atau lewati MDM/sandbox. |
| Wi-Fi berubah saat proses berlangsung atau hasil datang setelah timeout | Batasi satu transaksi. Gunakan pembacaan ulang dan restore bersyarat yang menjaga perubahan pengguna. |
| Status salah karena flag global, VPN, PAC atau layanan lain | Verifikasi SSID dan konfigurasi dari layanan yang dituju. Gunakan status belum diketahui bila sinyal tidak mencukupi. |
| Permintaan izin baru menambah cakupan akses | Ajukan perubahan capability secara terpisah sesudah dibuktikan perlu. |
