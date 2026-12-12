# Progres pengembangan

## Pintasan jaringan satu klik

Assisted Mode dapat menyimpan nama pintasan macOS yang sudah tersedia dan diizinkan untuk profil terkait. Setelah nama tersimpan, tombol panel meminta Shortcuts menjalankan pintasan melalui URL resmi. Hasil pembukaan URL tidak menentukan status Wi-Fi atau proxy. Settings tetap menyediakan akses manual dan pembacaan proxy. Konfigurasi serta kredensial jaringan tidak diimpor dari dokumen pengguna.

Build Release ARM64 lulus dengan `xcodebuild -scheme ClipDesk -configuration Release -destination 'platform=macOS,arch=arm64' build`. Suite `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` lulus 68 tes (`.build/ApprovedShortcut.xcresult)). Fixture memeriksa encoding nama, pemanggilan eksplisit, penolakan di Simulasi, pelepasan nama, dan status jaringan tetap tidak terverifikasi setelah URL diminta. Implementasi atau pengujian pintasan perpindahan aktual belum tersedia. [Panduan Shortcuts Apple](https://support.apple.com/guide/shortcuts-mac/run-a-shortcut-using-a-url-scheme-apd624386f42/mac)

## Network Switcher 7E · Regresi dan keamanan

- Sleep dan sesi tidak aktif membatalkan validitas snapshot proxy, termasuk hasil pembacaan yang masih berjalan.
- Simulasi menolak perpindahan biasa jika profil yang baru teramati tidak cocok dengan pasangan profil tersimpan. Pengaturan mengosongkan host dan port proxy nonaktif sebelum menyimpan ulang profil.
- Regresi di `SystemIntegrationTests.swift` mencakup perubahan profil eksternal, minimisasi preferensi, serta hasil Assisted yang tiba setelah sleep. Suite lengkap memakai clipboard dan layanan jaringan sintetis.
- Pemeriksaan source modul menunjukkan pembacaan flag SystemConfiguration dan pembukaan Pengaturan Sistem atas aksi pengguna. Pemeriksaan signature Release memastikan App Sandbox aktif dan entitlement koneksi keluar serta Location tidak disertakan.

Dengan Xcode penuh, `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` lulus 67 tes, 0 gagal, 0 dilewati (`.build/Network7E.xcresult`). `xcodebuild -scheme ClipDesk -configuration Release -destination 'platform=macOS,arch=arm64' build` lulus. `codesign --verify --strict` lulus. Produk berisi slice arm64 dan x86_64.

Pengukuran idle memakai harness Swift 6 teroptimasi yang memuat core aktual, dengan satu proses per mode dan jendela tunggu 5 detik. Puncak RSS dari `/usr/bin/time -l` adalah 7,19 MiB untuk OFF, 7,23 MiB untuk Assisted, dan 7,56 MiB untuk Simulasi. CPU user dan system tercatat 0,00 detik pada resolusi alat. Angka mencakup startup harness. Log ada di `.build/Network7EAudit/`. Angka ini belum memvalidasi overhead atau latensi UI untuk aplikasi penuh.

Uji perangkat nyata T18, perpindahan Wi-Fi dan proxy otomatis, serta pengukuran idle aplikasi penuh belum terverifikasi. Fase ini hanya mendukung Assisted dan Simulasi, dengan flag default OFF.

## Tombol Ganti Wi-Fi dan kompilasi Network Switcher

Assisted Mode menampilkan tombol Ganti Wi-Fi langsung di panel utama. Tombol membuka Pengaturan Sistem, sedangkan ikon pengaturan menuju panduan dan status proxy ClipDesk. Pembaca proxy ditempatkan bersama core Network Switcher agar target memakai satu berkas Swift untuk layanan dan tipe status.

Build Release ARM64 berhasil dengan `xcodebuild -scheme ClipDesk -configuration Release -destination 'platform=macOS,arch=arm64' build`. Suite `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` lulus 65 tes (`.build/AssistedShortcut.xcresult`), termasuk tata letak Assisted dan Simulasi pada popover sempit. Klik pada sesi aktif dan tampilan penanda lama di editor Xcode belum diperiksa langsung. Switching runtime dan penulisan proxy masih memerlukan jalur resmi yang kompatibel dengan App Sandbox.

## Network Switcher 7D · Assisted Mode dan status proxy

Settings menyimpan pilihan Assisted atau Simulasi. Assisted menjadi pilihan awal setelah modul diaktifkan. Panel membuka panduan Assisted melalui baris Jaringan. Tombol Buka Pengaturan Sistem memakai NSWorkspace atas permintaan pengguna. Pemilihan Wi-Fi, Network Location, dan perubahan proxy tetap dilakukan dari System Settings sesuai persetujuan IT.

Tombol Periksa status proxy sistem membaca flag global HTTP, HTTPS, PAC dan deteksi otomatis melalui SystemConfiguration. Pembacaan satu kali ini berjalan di luar main actor. Status yang tidak tersedia atau format flag yang tidak dikenal ditampilkan sebagai tidak diketahui. Tampilan menyertakan waktu pemeriksaan. Hasil pembacaan berada di memori, dan dihapus saat membuka Pengaturan Sistem, menonaktifkan modul atau berganti mode. Modul tidak menentukan SSID, profil aktif, keterjangkauan internet, atau efektivitas proxy untuk suatu aplikasi dari flag global. Tidak ada perubahan entitlements, deklarasi izin Lokasi, atau operasi tulis konfigurasi jaringan.

Uji Assisted memakai pembaca dan pembuka sistem yang diinjeksi. Pengujian mencakup pemanggilan eksplisit, pembatasan saat modul mati atau di Simulasi, interpretasi flag, dan invalidasi snapshot. Skema izin nyata untuk switching otomatis, persetujuan IT, Network Location terpisah dan status MDM masih belum terverifikasi. Switching nyata masih menunggu gate 7D.

Build Release ARM64 berhasil dengan `xcodebuild -scheme ClipDesk -configuration Release -destination 'platform=macOS,arch=arm64' build`. Suite `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` lulus 65 tes tanpa kegagalan atau skip (`.build/Network7DVerified.xcresult`). Pembacaan proxy sistem dan penekanan tombol pada sesi pengguna belum diuji langsung.

Referensi [SystemConfiguration](https://developer.apple.com/documentation/systemconfiguration/scdynamicstore-gb2), [Network Locations](https://support.apple.com/en-us/105129) dan [Pengaturan proxy macOS](https://support.apple.com/guide/mac-help/change-proxy-settings-on-mac-mchlp2591/mac).

## Network Switcher 7C · Antarmuka simulasi

Baris Mode Kerja di footer memakai toggle native hanya ketika profil mock sudah terverifikasi. Saat memproses, baris memperlihatkan tahap aktual dengan indikator yang mengikuti Reduce Motion. Status penyiapan, belum terverifikasi dan pemulihan membuka halaman Network Switcher. Pengaturan menempatkan ringkasan dan pemulihan sebelum profil Kerja/Umum yang dapat dibuka secara terpisah. Assisted Mode dapat dibuka dari bagian tersendiri.

Perubahan UI berada di `NetworkViews.swift`. Fixture `BootstrapTests.testNetworkFooterFitsSmallPopoverInLightAndDark` mencakup geometri 336 × 368 pt pada tema terang dan gelap, dengan dan tanpa profil terverifikasi. Pengujian VoiceOver secara interaktif dan switching jaringan aktual belum dilakukan. Tahap ini menjalankan layanan mock.

Build Release arm64 lulus dengan `xcodebuild -scheme ClipDesk -configuration Release -destination 'platform=macOS,arch=arm64' build` menggunakan Xcode penuh. Percobaan dalam sandbox sesi gagal mengakses identitas signing, lalu build bertanda tangan lulus dengan izin eksekusi Xcode. Suite `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` mencatat 64 lulus, 0 gagal, 0 dilewati (`.build/Network7CVerified.xcresult`).

## Network Switcher 7B · Simulasi dan Assisted Mode

Modul Network Switcher bersifat opsional dan dimulai OFF. Pengaturan menyimpan profil uji Kerja dan Umum secara lokal dengan namespace `networkSwitcher.*`. Validasi memeriksa SSID berbeda, panjang SSID dan hostname/IPv4 serta port HTTP/HTTPS. Klik Mulai simulasi dari profil Umum untuk menampilkan satu toggle Mode Kerja di panel. Label simulasi dan status verifikasi berasal dari snapshot mock. Backup berada di memori untuk satu transaksi terakhir dan tersedia untuk pemulihan di Settings. Peluncuran ulang memerlukan inisialisasi simulasi lagi.

Transaksi menunggu backup, memeriksa revisi sebelum switching, memverifikasi hasil, dan mencoba rollback bersyarat ketika verifikasi gagal. Jika kondisi sudah berubah, status pemulihan mencegah switching lanjutan. Assisted Mode membuka Pengaturan Sistem atas permintaan pengguna untuk pemilihan jaringan dan proxy resmi. Persetujuan IT, Network Location terpisah dan status MDM belum dikonfirmasi. Kemampuan switching otomatis aktual dan uji jaringan nyata tetap tertunda.

Berkas baru berada di `ClipDesk/Features/NetworkSwitcher/`. AppDelegate memasang layanan mock dan pembuka Settings. FoundationPanel dan SettingsPanel menampilkan kontrol. NetworkSimulationTests di SystemIntegrationTests mencakup flag, validasi, preferensi, verifikasi, klik ulang, backup gagal, rollback dan perubahan eksternal. BootstrapTests memeriksa geometri Settings pada dua ukuran panel.

Build Release arm64 lulus dengan `xcodebuild -scheme ClipDesk -configuration Release -destination 'platform=macOS,arch=arm64' build`. Regresi arm64 dengan `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` mencatat 63 lulus, 0 gagal, 0 dilewati (`.build/Network7BVerified.xcresult`). Gestur popover, VoiceOver, pembukaan Assisted Mode secara manual dan performa idle belum diukur.

## Network Switcher 7A · 8 Desember 2026

Audit selesai. Build Release arm64 berhasil dan 61 XCTest baseline lulus. Tahap core mock layak dilanjutkan setelah review pemilik. Switching nyata menunggu validasi sandbox dan persetujuan administrator. Lihat [laporan kelayakan](NETWORK_SWITCHER_FEASIBILITY.md) dan [rencana integrasi](NETWORK_SWITCHER_IMPLEMENTATION_PLAN.md).

## Perekaman otomatis · 8 Desember 2026

Pilihan eksplisit rekam otomatis dari sumber tidak dikenal tersimpan lintas peluncuran. Perekaman berhenti selama sesi tidak aktif dan memakai baseline clipboard baru setelah bangun. Jeda manual dan penolakan izin tetap berlaku. Cabut persetujuan atau reset mematikan pilihan. Login item dapat diaktifkan terpisah dari Pengaturan.

Build Release berhasil dengan `xcodebuild -scheme ClipDesk -configuration Release -destination 'platform=macOS,arch=arm64' build`. Suite `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` mencatat 61 lulus, 0 gagal, 0 dilewati (.build/AutomaticCaptureRetry.xcresult). Percobaan sebelumnya gagal pada fixture migrasi SQLite. Pengulangan dengan batas tunggu SQLite lulus. Sleep dan pergantian izin diuji dengan fixture.


## Audit kandidat universal · 6 Desember 2026

ZIP lokal `.build/ClipDesk-0.1.0-universal-development.zip` berisi kandidat Apple Development. Archive di `.build/ClipDesk-Portable-Development.xcarchive`. Gatekeeper menolak distribusi langsung (`spctl --assess --type execute`, exit 3). Identitas Developer ID Application belum tersedia. Notarization, validasi pada Mac kedua, dan runtime Intel/macOS 14 masih tertunda.

Reset semua data kini mencakup JPG sementara hasil drag. Tes migrasi V3 membandingkan snapshot SQLite tertutup sehingga checkpoint koneksi sumber tidak memengaruhi perbandingan. Suite final pada Mac arm64 mencatat 60 lulus, 0 gagal, 0 dilewati (.build/PortableFinal.xcresult). Build Release universal, signature, App Sandbox, minimum Mach-O 14.0 untuk kedua arsitektur, dan integritas ZIP terverifikasi.

Perintah utama menggunakan Xcode penuh:

```sh
xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test
xcodebuild -scheme ClipDesk -configuration Release -destination 'generic/platform=macOS' -archivePath .build/ClipDesk-Portable-Development.xcarchive 'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO archive
```

## Fokus panel menu bar · 6 Desember 2026

Klik ikon dan shortcut memakai jalur pembukaan yang sama. ClipDesk menyimpan aplikasi asal, meminta aktivasi, lalu menjadikan jendela popover sebagai key window saat tampil. Saat aplikasi kehilangan fokus, panel meminta penutupan melalui delegate agar draf tetap terlindungi. Pengembalian fokus ke aplikasi asal berlaku pada penutupan eksplisit oleh ClipDesk.

Build Release dan 60 XCTest lulus. Perintah verifikasi menggunakan `xcodebuild -scheme ClipDesk -configuration Release build` dan `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test`. Hasil .build/PanelFocus.xcresult mencakup popover native dengan anchor terisolasi dan callback kehilangan fokus. Klik fisik lintas aplikasi belum diuji manual.

## Copy Image dari browser · 6 Desember 2026

Mesin clipboard menerima item gambar yang dilengkapi HTML/RTF tanpa fallback teks dengan mengambil representasi raster. Jika tersedia beberapa encoding, mesin memilih satu dalam urutan PNG, JPEG, TIFF dengan batas ukuran transaksi. Tes baru memakai NSPasteboard privat berisi PNG sintetis, URL, dan HTML, lalu memverifikasi hasil capture di Riwayat beserta thumbnail.

Build Release lulus. Perintah verifikasi menggunakan `xcodebuild -scheme ClipDesk -configuration Release build` dan `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test`. Hasil .build/BrowserCopyImage.xcresult mencatat 60 tes lulus, 0 gagal, 0 dilewati. Klik Copy Image pada browser pengguna belum diuji langsung.

## Drop file JPG ke area unggah · 6 Desember 2026

Riwayat dan Koleksi menyediakan URL file JPG melalui NSDraggingItem dan NSURL. Pegangan 42 × 29 pt menampilkan ikon tangan, animasi saat hover, dan menghormati Reduce Motion. Sesuai persetujuan pemilik, JPG dibuat di direktori privat saat drag. Drag yang dibatalkan membersihkan file, drop memberi waktu sepuluh menit bagi penerima, dan startup membersihkan sisa sesi sebelumnya. Pengecualian tercantum dalam PRD.

Build Release lulus. Perintah verifikasi menggunakan `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` dan `xcodebuild -scheme ClipDesk -configuration Release build`. Sebanyak 59 XCTest lulus (.build/JPGDrag.xcresult). Uji sintetis memeriksa URL file pada pasteboard privat, ekstensi dan codec JPEG, dimensi asli dari kedua tab, mode 0600, dan pembersihan startup. Belum ada uji gestur end-to-end ke situs pihak ketiga.

## Seret gambar dari kartu · 6 Desember 2026

Ikon seret pada kartu gambar Riwayat dan Koleksi menawarkan file PNG melalui NSFilePromiseProvider. Data asli dimuat saat penerima meminta file. Untuk transaksi multi-item, ekspor mengambil item gambar pertama. PNG dipertahankan, JPEG dan TIFF dikonversi pada resolusi asli. ClipDesk menulis ke URL pemberian penerima, tanpa menyiapkan file plaintext di cache aplikasi.

Verifikasi memakai `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` dan build Release. Suite mencatat 59 lulus, 0 gagal, 0 dilewati (.build/FileDrag.xcresult). Tes menggunakan delegate file promise dan gambar sintetis dari kedua tab. Penyesuaian terakhir untuk kartu gambar tanpa thumbnail terkompilasi di Release. Drop menggunakan mouse ke Finder dan browser belum diuji langsung.

## Tab Tugas · 6 Desember 2026

Tugas mendukung judul, catatan, tanggal, tiga prioritas, lima status, filter Hari ini/Semua, dan jumlah selesai. Item aktif diurutkan berdasarkan prioritas. Tombol centang menyelesaikan atau membuka kembali tugas. Editor dan aksi hapus tersedia dari menu kartu. Detail penyimpanan tercatat di [ADR 0008](adr/0008-local-work-tasks.md).

Build Debug dan Release lulus. Verifikasi memakai `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` serta `xcodebuild -scheme ClipDesk -configuration Release -destination 'platform=macOS,arch=arm64' build`. Tes baru mencakup penyimpanan terenkripsi, pembukaan ulang, perubahan status, dan hapus. Satu pengujian penuh mencatat kegagalan perbandingan byte migrasi V3 yang sebelumnya pernah terjadi. Pengulangan mencatat 58 lulus, 0 gagal, 0 dilewati (.build/WorkTasksRepeat.xcresult). Tampilan tab dan interaksi popover belum diperiksa manual.

## Status perekaman dan ruang kartu Riwayat

Header menampilkan kondisi perekaman yang diketahui, termasuk jeda, izin, penyimpanan, dan kesiapan memulai. Saat siap, kontrol Riwayat diberi label Mulai perekaman dan ditutup setelah sesi berhasil dimulai. Daftar memakai tinggi panel yang tersedia. Ikon Salin dan Hapus riwayat berada tepat di atas footer panel, dengan tooltip dan konfirmasi hapus.

`xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` lulus dengan 57 tes. `xcodebuild -scheme ClipDesk -configuration Release -destination 'platform=macOS,arch=arm64' build` lulus. Hasil tes ada di .build/HistoryLayout.xcresult. Posisi kartu dan tombol pada popover belum diperiksa manual.

## Koleksi saat panel dibuka kembali

Visibilitas popover kini diamati SwiftUI. FoundationPanel memasang workspace ketika repository tersedia sehingga pembukaan ulang memicu pencarian pada tab yang sedang dipilih. Regresi WorkspaceTests menggunakan item sintetis, store memori, dan mode koleksi saja.

Verifikasi dengan `xcodebuild -scheme ClipDesk -destination "platform=macOS,arch=arm64" -parallel-testing-enabled NO test` serta `xcodebuild -scheme ClipDesk -configuration Release build`. Release lulus. Pada putaran pertama tes buka ulang lulus, satu tes perbandingan byte file migrasi V3 gagal (.build/ReopenCollection.xcresult). Pengulangan suite penuh lulus (.build/ReopenRepeat.xcresult). Penyebab hasil migrasi yang berubah belum dipastikan. Interaksi klik popover dengan koleksi pengguna belum diuji manual.

## UI sticky note · 5 Desember 2026

Riwayat dan Koleksi menggunakan grid adaptif dengan enam warna kertas stabil per item, sudut terlipat, menu aksi, dan garis pilihan. Header, footer, dan navigasi Pengaturan menggunakan SF Symbols dengan label atau tooltip. Persetujuan, konfirmasi hapus, dan pesan keamanan tetap tertulis. Berkas berubah di Features/Workspace/WorkspacePanel.swift, Features/MenuBar/FoundationPanel.swift, dan Features/Settings/SettingsPanel.swift.

Verifikasi dengan Xcode penuh dan destination platform=macOS,arch=arm64: `xcodebuild -scheme ClipDesk -configuration Debug -parallel-testing-enabled NO test` dan `xcodebuild -scheme ClipDesk -configuration Release build` lulus. Hasil .build/StickyNotes.xcresult mencatat 56 lulus, 0 gagal, 0 dilewati, termasuk geometri Pengaturan pada dua ukuran panel. Tampilan kartu terang/gelap dan VoiceOver belum diuji manual.

## Pemeriksaan target Xcode dan pencarian · 5 Desember 2026

Target aplikasi mengikuti folder ClipDesk melalui synchronized group Xcode. Kedua file entitlement dikecualikan dari resource dan tetap digunakan oleh konfigurasi signing masing-masing. Daftar input compiler Debug dan Release cocok dengan semua 19 sumber Swift di disk. Panel pencarian kini mengakhiri indikator loading pada early return, mencegah pemuatan halaman ganda, dan memeriksa pembatalan sebelum menerbitkan offset. Pemeriksaan snapshot file dalam RepositoryTests diperjelas untuk menghilangkan warning Swift.

Dengan DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer, jalankan dari root project:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -scheme ClipDesk -destination "platform=macOS,arch=arm64" -derivedDataPath .build/AuditProject -parallel-testing-enabled NO test
xcodebuild -scheme ClipDesk -configuration Release -destination "platform=macOS,arch=arm64" -derivedDataPath .build/AuditRelease build
codesign --verify --strict --verbose=2 .build/AuditRelease/Build/Products/Release/ClipDesk.app
```

Xcode dan SDK 27.2, MacBook Air arm64 pada macOS 27.0.1. Debug dan Release terbangun, 56 XCTest lulus, 0 gagal, 0 dilewati (.build/AuditFinalTest.xcresult). Build melalui perintah build pada workspace ClipDesk di aplikasi Xcode juga menghasilkan succeeded, 0 build errors. Signature Release valid, App Sandbox aktif, get-task-allow false. Penanda inline pada editor, interaksi pencarian cepat, dan runtime macOS 14 masih perlu verifikasi visual atau manual.

## Diagnostik Xcode dan pesan WindowServer

Pemeriksaan 5 Desember 2026. Build bersih memakai DerivedData ClipDesk yang sama dengan Xcode, serta menulis ulang hasil kompilasi ke index store. Log mencatat kompilasi `GlobalShortcut.swift`, `LoginItem.swift`, `DirectPaste.swift`, dan `LocalDataReset.swift`. Ringkasan result bundle menunjukkan **0 error dan 0 warning yang dilaporkan Xcode**. Error simbol pada screenshot tidak muncul pada build itu. Status Issue Navigator di jendela Xcode belum diverifikasi langsung.

Unified Log menunjukkan pesan `Unable to obtain a task name port right for pid 167` berasal dari framework `com.apple.BaseBoard` saat proses ClipDesk berjalan. Pemeriksaan PID menunjukkan 167 adalah proses sistem WindowServer. LLDB meluncurkan build Debug dan berhenti di breakpoint `AppDelegate.swift:103`. Proses uji berjalan dengan capture dan shortcut nonaktif lalu dihentikan setelah breakpoint terverifikasi. Tidak diperlukan perubahan kode, signing, atau izin sistem.

```sh
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' COMPILER_INDEX_STORE_ENABLE=YES \
  clean build -resultBundlePath .build/XcodeDiagnostics-Rebuild.xcresult
xcrun xcresulttool get build-results --path .build/XcodeDiagnostics-Rebuild.xcresult
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO \
  -test-timeouts-enabled YES -maximum-test-execution-time-allowance 120 \
  -resultBundlePath .build/XcodeDiagnostics-Test.xcresult test
```

XCTest hasil rebuild **56 lulus, 0 gagal, 0 dilewati**. Log berada di `.build/xcode-diagnostics-{rebuild,lldb,test}.log`. Jika penanda lama masih terlihat di editor, bersihkan dari jendela project yang terbuka dengan **Product → Clean Build Folder** dan jalankan scheme ClipDesk di My Mac. [Panduan Xcode dari Apple](https://developer.apple.com/forums/thread/835883)

## Ikon status penyimpanan di header

Status siap memakai ikon perisai kecil di kanan atas header dengan tooltip dan label aksesibilitas. Tab **Riwayat** dan **Koleksi** bergeser naik karena kartu status siap dihapus. Pesan kegagalan penyimpanan, pemeriksaan, reset, dan tombol coba lagi tetap tampil di panel ketika relevan. Perubahan UI berada di `ClipDesk/Features/MenuBar/FoundationPanel.swift`.

Empat sumber pada laporan error Xcode, `GlobalShortcut.swift`, `LoginItem.swift`, `DirectPaste.swift`, dan `LocalDataReset.swift`, tercantum dalam Compile Sources dan daftar compiler target ClipDesk. Build Debug menggunakan DerivedData Xcode dan menulis ke index store project. Error simbol pada tangkapan layar tidak muncul dalam build. Tampilan Issue Navigator setelah build belum diperiksa langsung.

Build Release lulus dan **56 XCTest lulus, 0 gagal, 0 dilewati**, termasuk lifecycle popover dan regresi geometri Pengaturan. Log di `.build/storage-icon-{xcode-debug,fresh-debug,test,release}.log`. Hasil XCTest di `.build/StorageIcon-Verified.xcresult`.

```sh
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' COMPILER_INDEX_STORE_ENABLE=YES build
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/StorageIconFresh build
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/PanelLayout \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -maximum-test-execution-time-allowance 120 \
  -resultBundlePath .build/StorageIcon-Verified.xcresult test
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/PanelLayoutRelease build
```

## Penyegaran ikon dan tombol panel

Pemeriksaan 5 Desember 2026. Panel memakai simbol yang lebih ringkas untuk header, keluar, tindakan koleksi, dan status menu bar. Aksi utama seperti **Salin** dan **Simpan** memakai tombol biru. Aksen jingga menandai **Jeda riwayat**, aksen merah menandai penghapusan, dan indikator hijau mendampingi teks **Perekaman aktif**. Tombol yang hanya menampilkan ikon memiliki label aksesibilitas dan tooltip. Aksi, shortcut dan konfirmasi yang ada dipertahankan.

Perubahan ada di `AppDelegate.swift`, `FoundationPanel.swift`, `WorkspacePanel.swift`, dan `SettingsPanel.swift`. Build Debug saat XCTest dan build Release lulus. **56 XCTest lulus**, termasuk lifecycle popover dan geometri lima halaman Pengaturan pada 390 × 510 serta 336 × 368 pt. Warna belum diperiksa secara visual pada light mode dan dark mode.

```sh
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/PanelLayout \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -maximum-test-execution-time-allowance 120 \
  -resultBundlePath .build/PanelStyle-Verified.xcresult test
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/PanelLayoutRelease build
```

Log di `.build/panel-style-{test,release}.log`.

## Phase 6 — Hardening & Release · PARTIAL

Pemeriksaan 5 Desember 2026 pada MacBook Air M2, macOS 27.0.1, Xcode 27.2 dan SDK 27.2. Paket pengembangan lokal **0.1.0 (1)** dibuat dan ditandatangani dengan Apple Development. Swift 6, strict concurrency, App Sandbox, dan target deployment macOS 14.0 tercermin dalam konfigurasi dan artefak. Status PARTIAL mencakup uji interaktif, pengukuran jangka panjang, dan kompatibilitas runtime yang masih terbuka.

### Perubahan dan audit

- `BootstrapTests.swift` menutup skip lama dengan fixture consent terisolasi. Smoke memeriksa status item, host aksesori, 31 siklus buka-tutup popover dengan anchor AppKit sintetis, dan round trip Data Protection Keychain dengan slot fixture unik. Klik fisik ikon menu bar masih memerlukan verifikasi.
- `ClipboardEngineTests.swift` menambah migrasi V3 ke V4 dengan blob ciphertext yang berisi data sintetis, pemeriksaan byte-for-byte saat kunci hilang, dan verifikasi salinan riwayat serta koleksi setelah store dibuka ulang. Fixture V1 dan V2 masih dijalankan. Model dan format produksi tetap sama.
- `WorkspaceTests.swift` menambah benchmark store sementara dengan 2.000 riwayat dan 1.000 koleksi serta pencarian tepat 100 dan 50 hasil.
- `README.md` dan `docs/RELEASE.md` memuat cara instalasi lokal, changelog, pemberitahuan privasi, dan status lisensi. Lisensi distribusi menunggu keputusan pemilik.
- Review sumber mencakup consent sebelum pembuatan engine clipboard, pembatasan saat lock/sleep, wrapping AES-256-GCM dan AAD, kunci HMAC terpisah, pembacaan blob dengan batas ukuran, dan proteksi data SQLite. SwiftData memakai konfigurasi lokal `.none` untuk CloudKit. Sumber aplikasi tidak membuka koneksi jaringan atau meluncurkan proses helper. Arsip lolos signature dan Hardened Runtime dengan App Sandbox. Entitlement network client/server, iCloud, dan debugger tidak ada di Release. [Dokumentasi App Sandbox Apple](https://developer.apple.com/documentation/xcode/configuring-the-macos-app-sandbox)
- Batas review migrasi. SwiftData dapat menjalankan perubahan skema saat membuka container, sebelum store seal diperiksa pada kunci yang ada tetapi keliru. Reader menolak seal tersebut sebelum memakai payload. Byte-for-byte dibuktikan khusus untuk kunci hilang.

### Gate P0

| Gate | Hasil aktual |
|---|---|
| T01–T06, T08–T10, T12–T19, T25, T27 | Regresi otomatis lulus, termasuk consent, pasteboard privat, enkripsi, tamper, recovery dan reset. T02 memakai anchor sintetis untuk popover. Delivery hotkey dari aplikasi lain tetap merupakan uji manual. |
| T07, T11 | Round trip representasi tabel/RTF/HTML dan alur izin simulasi lulus. Excel, Numbers, Sheets, serta prompt dan penolakan general pasteboard asli masih perlu sesi sintetis yang disetujui. |
| T20–T22 | Test fake lifecycle, layanan login, dan geometri panel lulus. Login item setelah relogin, sleep/lock fisik, navigasi keyboard menyeluruh, VoiceOver, pengaturan pengurangan gerak/transparansi dan multi-monitor belum diverifikasi secara interaktif. |
| T23 | Pengujian stress 2.005 capture di store in-memory mempertahankan batas 2.000. Benchmark disk mengisi 2.000 history dan 1.000 saved. Rapid change dan gambar yang mendekati batas belum digabungkan dalam satu sesi stress. |
| T24 | Audit entitlement lulus. Sebelas sample `lsof -nP -a -p PID -i` selama 300 detik tidak menemukan soket Internet pada PID Release saat idle. Temuan terbatas pada waktu sample dengan capture mati. |
| T26 | Migrasi fixture V1, V2, V3 ke V4 lulus. Tes kunci hilang mempertahankan store dan blob V3. Inisialisasi file rusak mempertahankan file fixture. |
| T28 | Arsip dan ZIP arm64 lolos audit dan verifikasi ulang signature setelah ekstraksi. App hasil ekstrak berhasil diluncurkan lewat Launch Services pada macOS 27.0.1 di M2. Pemeriksaan dilakukan dengan capture mati dan panel tertutup. Paket untuk penggunaan lokal. |
| T30 | Baseline terukur di bawah. Pengujian baterai 30 menit, stabilitas delapan jam dan latensi clipboard end-to-end masih terbuka. |

### Benchmark

| Metrik | Hasil dan batas |
|---|---|
| RAM dan CPU idle Release | Physical footprint akhir 11,6 MiB dan puncak 12,1 MiB menurut `vmmap`. CPU rata-rata sekitar 0,0033% dari satu core selama 300 detik berdasarkan delta CPU `ps` 0,01 detik. Capture dan shortcut nonaktif, panel tertutup dan store tidak dibuka. Sample `top` melaporkan footprint 12M. |
| Panel warm | Notifikasi AppKit `didShow` p95 < 1 ms, dibulatkan ke bawah, dalam 30 pembukaan sesudah warm-up. Tes Debug memakai onboarding sintetis dan animasi dimatikan. Belum mengukur waktu frame terlihat pada Release berisi riwayat. |
| Commit teks | p95 1 ms pada 30 penulisan terakhir, dari panggilan repository sampai commit store sintetis Debug. Belum mencakup perubahan clipboard, interval polling, atau UI. |
| Search riwayat | Run pertama 7 / 441 ms sampai hasil pertama / seluruh hasil. Tujuh run warm p95 6 / 479 ms. |
| Search koleksi | Run pertama 5 / 180 ms sampai hasil pertama / seluruh hasil. Tujuh run warm p95 6 / 208 ms. |
| Ukuran paket | App arm64 1.237.903 byte untuk file reguler. ZIP 475.680 byte. |

Pengukuran search memakai store SQLite yang dibuka ulang setelah penanaman fixture dengan cache OS yang mungkin masih hangat. Timing mulai setelah debounce dan berakhir di repository. Sinkronisasi frame serta waktu UI tidak tercakup. Set pengukuran ini mencakup query teks, dengan sort waktu standar.

### Perintah dan hasil

```sh
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/PanelLayout \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -maximum-test-execution-time-allowance 120 \
  -resultBundlePath .build/Phase6-Final.xcresult test
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/PanelLayoutRelease \
  -archivePath .build/ClipDesk-0.1.0-arm64.xcarchive ARCHS=arm64 ONLY_ACTIVE_ARCH=YES archive

app=.build/ClipDesk-0.1.0-arm64.xcarchive/Products/Applications/ClipDesk.app
ditto -c -k --keepParent "$app" .build/ClipDesk-0.1.0-arm64-local.zip
codesign --verify --strict --verbose=1 "$app"
codesign -d --entitlements :- "$app"
xcrun lipo -archs "$app/Contents/MacOS/ClipDesk"
xcrun vtool -show-build "$app/Contents/MacOS/ClipDesk"
```

Debug/XCTest **56 lulus, 0 dilewati, 0 gagal**. Release archive lulus. Bukti di `.build/phase6-test-final.log`, `.build/Phase6-Final.xcresult`, `.build/phase6-arm64-archive.log`, dan `.build/Phase6Audit/`. Gunakan path result bundle baru untuk ulangan. Percobaan UI pertama gagal saat tombol status item tambahan tidak bisa dijadikan anchor. Ulangan memakai jendela AppKit sintetis. Arsip awal berisi dua slice meskipun destination arm64, sehingga arsip final dibangun dengan arsitektur eksplisit dan diverifikasi lewat `lipo`. Pengamatan idle lima menit memakai arsip awal melalui Launch Services. Peluncuran dari ZIP final diuji terpisah. Perintah pengamatan dan bukti ada di `.build/Phase6Audit/observe.zsh`, `runtime-launchservices.log`, dan `arm64-extracted-launch.log` di direktori audit.

### Langkah verifikasi pemilik

- Jalankan paket lokal sesuai [README](../README.md) dengan fixture sintetis. Uji klik dan quit, keyboard, izin clipboard, paste langsung dan relogin pada sesi uji yang sesuai.
- Verifikasi runtime macOS 14 serta kompatibilitas aplikasi tabel. Untuk distribusi eksternal, pilih lisensi dan metode signing, lalu lakukan notarization dan uji Gatekeeper sesuai metode distribusi. Untuk data nyata kantor, persetujuan IT dan pemilik data merupakan syarat rilis.
- Artefak dan log build diabaikan Git. Tidak ada staging, commit, remote, atau publikasi.

## Perbaikan panel terpotong

Pemeriksaan 5 Desember 2026. Pengaturan dengan lima segmen berkontribusi pada lebar minimum yang bisa melebihi viewport popover. Shell SwiftUI sekarang menerima lebar aktual dari host AppKit, membatasi lebar konten ke viewport, dan mempertahankan judul serta footer saat isi digulir. Pengaturan memakai menu pemilih bagian dengan satu area gulir. Baris aksi panjang di pengaturan, footer, dan konfirmasi editor menumpuk ketika ruang horizontal tidak cukup.

- File yang diubah mencakup `FoundationPanel.swift`, `SettingsPanel.swift`, `WorkspacePanel.swift`, dan `BootstrapTests.swift`.
- Regresi layout mengukur posisi judul, konten lima bagian Pengaturan, dan footer pada host AppKit dengan viewport 390 × 510 dan 336 × 368 pt. Fixture memakai persetujuan dan jeda sintetis, dengan izin paste langsung disimulasikan ditolak.
- Build Debug dan Release lulus. Signature Release lolos verifikasi dan entitlement App Sandbox aktif. XCTest **53 lulus, 1 dilewati, 0 gagal**. Smoke ikon menu bar pada profil nyata dilewati untuk mengisolasi penyimpanan. Pergantian monitor dan runtime macOS 14 belum diuji. General pasteboard tidak digunakan untuk pengujian layout.
- Untuk mencoba, hentikan ClipDesk yang sedang berjalan, jalankan build baru dengan **⌘R**, buka **Pengaturan**, lalu pindah bagian lewat menu **Bagian pengaturan**. Judul dan footer tetap dapat dijangkau saat menggulir isi.

```sh
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/PanelLayout build
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/PanelLayout \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -maximum-test-execution-time-allowance 60 \
  -resultBundlePath .build/PanelLayout-Verified.xcresult test
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/PanelLayoutRelease build
```

Log tersedia di `.build/panel-layout-{debug,test,release}.log`. Gunakan path result bundle baru saat mengulang XCTest.

## Perbaikan panel dan opsi paste langsung

Pemeriksaan 5 Desember 2026. File shortcut, login item, dan reset terdaftar di Compile Sources target ClipDesk serta terlihat dalam daftar sumber build Xcode. Build dengan DerivedData baru lulus. Error kehilangan simbol pada tangkapan layar tidak muncul kembali dalam verifikasi.

Popover memakai ukuran yang dibatasi visible frame layar. Judul dan footer tetap di tempat sementara konten tengah bisa digulir. Klik baris atau Enter sekarang langsung menyalin. Dengan opsi paste langsung aktif, aksi tersebut juga menyiapkan pengiriman ⌘V. Tombol **Salin** tetap copy saja.

Persetujuan pengguna mencakup fitur paste langsung opsional. **Pengaturan → Umum** memungkinkan pengguna meminta izin pengiriman event dan mengaktifkan opsi. App Sandbox dan entitlements tetap berlaku. [ADR 0007](adr/0007-direct-paste.md)

Debug dan Release lulus. XCTest **52 lulus, 1 dilewati, 0 gagal**. Ukuran panel diuji pada geometri layar kecil dan besar. Tes paste memakai backend fake dan pasteboard privat, serta memverifikasi fokus PID, secure input, token clipboard, dan urutan write-sebelum-dispatch. Smoke panel pada profil nyata dan pengiriman ⌘V setelah izin Aksesibilitas diberikan belum dilakukan. Log tersedia di `.build/paste-{debug,test,release}.log`, result bundle `.build/DirectPaste.xcresult`.

## Phase 5 — System Integration · Terverifikasi pada fixture dan API native terisolasi

Pemeriksaan 5 Desember 2026. Fase 6 belum dimulai.

- `Core/System/{GlobalShortcut,LoginItem,AppPreferences}.swift` dan `Features/Settings/SettingsPanel.swift` menambah shortcut global, status login item, preferensi tampilan, penutupan setelah salin, jeda, filter privasi, pengecualian aplikasi dan batas penyimpanan. UI tetap berbahasa Indonesia.
- `AppDelegate.swift` menghubungkan lifecycle macOS, shortcut native, dan fokus panel. `AppCoordinator.swift` memblokir capture ketika sesi/display tidak aktif dan menjaga jeda saat bangun. `LocalRepository.swift`, `LocalDataReset.swift`, dan `KeyStore.swift` menambah konfirmasi retensi dan reset bertahap. [ADR 0006](adr/0006-system-integration-and-reset.md)
- `SystemIntegrationTests.swift` mencakup status login lewat fake dan pembacaan status OS, konflik shortcut native, jeda dan lifecycle sintetis, konfirmasi retensi, serta reset. Tes penghapusan asli hanya memakai akun Keychain fixture dengan UUID unik.

| Gate | Hasil |
|---|---|
| T19 | Registrasi eksklusif HIToolbox menolak shortcut fixture duplikat dan sukses setelah dilepas. Fake menguji rollback, persistensi, kombinasi tidak valid dan disable. Delivery fisik dari aplikasi lain masih perlu smoke manual. |
| T20 | Status ServiceManagement nyata dibaca. Fake menguji register, approval, gagal dan unregister. Registrasi startup aktual dan relogin belum dilakukan. |
| T21 | Simulasi sleep, display sleep dan session switch lulus. Jeda manual bertahan dan capture dimulai lagi dari baseline baru. Sleep/lock fisik belum dilakukan. |
| T25 | Reset pada store sementara menghapus DB, artefak, preferensi capture, dan key, mempertahankan file di luar store dan isi pasteboard privat. Simulasi kegagalan Keychain menghasilkan marker, blokir reopen, lalu retry sukses. Slot Keychain UUID fixture dihapus secara terisolasi. |

```sh
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase5 build
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase5 \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -maximum-test-execution-time-allowance 60 \
  -resultBundlePath .build/Phase5-Verified.xcresult test
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase5 build
```

Build Debug dan Release berhasil. XCTest **48 lulus, 1 dilewati, 0 gagal**. Smoke popover lama dilewati untuk profil dengan consent tersimpan. Log di `.build/phase5-{debug,test,release}.log`. Gunakan path result bundle baru saat mengulang. Tidak ada pengujian general pasteboard pengguna atau perubahan login item akun pengguna selama verifikasi.

Untuk mencoba non-destruktif, jalankan ClipDesk di Xcode, buka ikon menu bar, lalu **Pengaturan** atau **⌘,**. **Shortcut** menampilkan kombinasi aktif atau kode konflik. **Umum** menampilkan status login item yang dikembalikan macOS. Uji relogin dan interaksi fisik dengan app terpasang menggunakan data sintetis sebelum menganggap integrasi sistem terverifikasi penuh.

## Phase 4 — Workspace · Terverifikasi pada fixture

Pemeriksaan 5 Desember 2026. Koleksi tersedia juga dalam mode **Gunakan koleksi saja**. Fase 5 belum dimulai.

- `WorkspaceModels.swift` dan `WorkspaceRepository.swift` menambahkan folder satu tingkat, Umum, editor, favorit, template teks statis, pin dari riwayat, duplikasi, dan pemindahan. Penghapusan folder menawarkan pemindahan ke Umum atau konfirmasi penghapusan berdasarkan jumlah item. Koleksi memiliki kuota sendiri dan tidak terkena TTL riwayat.
- `LocalRepository.swift` dan `CryptoService.swift` menambah skema v4, envelope koleksi dan recovery yang mempertahankan blob koleksi. Blob dan thumbnail disalin secara mandiri saat menyimpan dari riwayat. [ADR 0005](adr/0005-workspace-collections.md)
- `WorkspacePanel.swift`, `FoundationPanel.swift`, `AppCoordinator.swift`, dan `AppDelegate.swift` menambah tab, filter, paging, pencarian, editor, dan pratinjau sesuai permintaan. Navigasi panel memakai ↑/↓, Enter, ⌘F, ⌘⇧S dan Esc. Editor meminta konfirmasi jika perubahan belum disimpan. Sleep atau session resign membuang draft in-memory saat menutup panel.
- `ClipboardEngine.swift` memungkinkan impor gambar saat pengguna memilih aksi eksplisit dan izin OS terkonfirmasi. `ImageThumbnail.swift` mendukung preview hingga 256 px dari thumbnail terenkripsi. Pengujian memakai board privat, fake, dan fixture sintetis.

| Gate | Hasil |
|---|---|
| T12 | Pencarian Unicode/diakritik, pencocokan beberapa kata, filter, offset batch, dan pembatalan lulus. Tidak ada indeks disk. Sorting nama dan pencarian isi belum diprofilkan pada set besar. |
| T13 | CRUD dan keunikan folder, pindah ke Umum, hapus dengan jumlah terkonfirmasi, validasi judul dan tautan, editor, favorit, duplikasi, sort nama, template literal, serta copy mode koleksi lulus. |
| T14 | Item permanen teks bertahan setelah TTL, clear, dan buka ulang database. Gambar dan thumbnail koleksi bertahan setelah clear dan sweep riwayat. Sentinel di nama/judul/catatan/isi tidak ditemukan di file fixture. |
| T22 | SwiftUI memakai system appearance, focus, label aksesibilitas, dan shortcut. Uji interaktif keyboard-only, VoiceOver, Reduce Motion/Transparency, dan multi-monitor belum dilakukan. Smoke popover lama dilewati karena profil pengguna mempunyai consent tersimpan. |

```sh
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase4 build
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase4 \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -maximum-test-execution-time-allowance 60 \
  -resultBundlePath .build/Phase4-Verified.xcresult test
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase4 build
```

Log di `.build/phase4-{debug,test,release}-final.log`. Gunakan path result bundle baru saat mengulang. XCTest final **40 lulus, 1 dilewati, 0 gagal**, termasuk tes Keychain asli. Build Debug dan Release berhasil.

Untuk mencoba, jalankan ClipDesk di My Mac. Buka **Koleksi → Tambah** untuk membuat teks, tautan atau template statis. Pilih item lalu tekan **Salin** atau Enter. Gunakan fixture sintetis. Aksi **Gambar dari clipboard** memerlukan izin baca yang sudah dikonfirmasi. UI mode koleksi tidak mengaktifkan capture. General pasteboard pengguna, runtime macOS 14, dan kompatibilitas aplikasi kantor belum diuji.

## Phase 3 — Image & Resource Controls · Terverifikasi pada fixture

Pemeriksaan 5 Desember 2026. Phase 3 menambahkan capture dan restore gambar, batas transaksi, kuota dan TTL riwayat, serta pemulihan artefak. Phase 4 belum dimulai.

- `ClipboardEngine.swift` dan `PrivacyPolicy.swift` menerima PNG, TIFF satu gambar, dan JPEG. Batasnya 20 MiB per representasi gambar, 40 megapiksel, 12.000 px per sisi, 1 MiB teks per item, dan 25 MiB/10 item per transaksi. Filter teks besar berjalan di actor repository. Format lain, gambar multipage, dan sumber file Finder tidak diimpor sebagai gambar.
- `ImageThumbnail.swift`, `HistoryBlobStore.swift`, `LocalRepository.swift`, dan `CryptoService.swift` menyimpan original dan thumbnail sebagai blob AES-GCM terpisah. Skema SwiftData v3 mempertahankan record lama. Kuota riwayat default 500 MiB dan 2.000 item, TTL tujuh hari, cadangan disk 250 MiB. Sweep awal dan berkala mempertahankan file committed, membuang staging/orphan yang cukup lama dan menandai blob hilang. Lihat [ADR 0004](adr/0004-image-storage-and-retention.md).
- `AppCoordinator.swift` dan `FoundationPanel.swift` menambahkan toggle **Simpan gambar**, thumbnail sesuai permintaan, dan status ruang disk/kegagalan restore. Gambar utuh hanya dimuat saat restore. `ImageStorageTests.swift` menambahkan fixture image, retensi, recovery, dan stress. Fixture lama disesuaikan untuk batas baru dan diuji dengan migrasi.

| Gate | Hasil |
|---|---|
| T06 | PNG/TIFF/JPEG kembali byte-identik pada board privat. Thumbnail 256 px tervalidasi dan terenkripsi dengan AAD tersendiri. Codec tidak cocok, data cacat, dan dimensi/ukuran di atas batas ditolak. |
| T15 | TTL, count, dan byte quota diuji terpisah. Item yang terlalu besar ditolak tanpa menghapus item lama. Koleksi permanen belum tersedia untuk uji shared reference. |
| T18 | Sweep fixture menghapus staging/orphan lama, mempertahankan data committed dan staging baru, serta menolak symlink pengganti. Kegagalan tulis thumbnail setelah blob original dibuat menggulung balik operasi. |
| T23 | Stress sintetis 2.005 capture, terbatas menjadi 2.000 record dan halaman 40 item. Capture besar dan regresi perubahan clipboard cepat diuji dengan fixture. CPU, RAM, baterai, dan stress koleksi permanen belum diukur. |

```sh
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase3 build
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase3 \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -maximum-test-execution-time-allowance 60 \
  -resultBundlePath .build/Phase3-Verified.xcresult test
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase3 build
```

Debug dan Release berhasil. XCTest final mencatat **33 lulus, 1 dilewati, 0 gagal**, termasuk Data Protection Keychain asli. Smoke menu bar dilewati untuk profil dengan consent tersimpan. Audit Release lulus dengan App Sandbox aktif, tanpa entitlement jaringan, dan debugger dinonaktifkan. Log final berada di `.build/phase3-{debug,test,release}-final.log`. Gunakan path result bundle baru saat mengulang. Pengujian tidak membaca atau menulis general pasteboard pengguna. Smoke visual panel, runtime macOS 14, perilaku low disk pada volume fisik, dan kill nyata saat transaksi belum dilakukan. Jika mencoba di Xcode, gunakan gambar sintetis dan aktifkan **Simpan gambar** sebelum memulai sesi capture.

## Phase 2 — Clipboard Engine · Terverifikasi pada fixture

Pemeriksaan 5 Desember 2026. Phase 2 menambahkan engine teks, URL, RTF/HTML, tabel, transaksi berurutan, deduplikasi dan restore. Phase 3 belum dimulai.

### Perubahan

- `Core/Clipboard/ClipboardEngine.swift` mengamati change token, menyaring izin dan metadata sebelum payload, menjaga urutan item, dan mencatat ownership token restore. `Core/Persistence/LocalRepository.swift` menambahkan schema SwiftData v2 dengan migrasi ringan, riwayat terenkripsi AES-GCM dan HMAC, pengurutan, serta penghapusan. `CryptoService.swift` memisahkan AAD history dari payload lama.
- `AppCoordinator.swift` dan `AppDelegate.swift` menjalankan satu loop berjadwal 500 ms hanya setelah consent, izin, storage siap, dan aksi mulai sesi. Pause, cabut consent, sleep, session resign, dan quit menghentikan loop. Mulai kembali mengambil baseline baru. Restore memakai tindakan eksplisit. Kegagalan tulis terlihat di UI. Preview dilepas saat panel ditutup.
- `FoundationPanel.swift` menambahkan riwayat terbaru, tombol Copy melalui baris, hapus, dan kontrol sesi. Layout memakai lebar konsisten serta fallback vertikal untuk aksi. Tampilan setelah perubahan state belum diverifikasi secara visual.
- `ClipDeskTests/Integration/ClipboardEngineTests.swift` memakai fake, board privat, dan store sementara. Tidak ada payload general pasteboard pengguna yang dibaca atau ditulis selama pengujian.

### Verifikasi

| Gate | Hasil aktual |
|---|---|
| T03 | Unicode, spasi, emoji, newline dan urutan item kembali utuh di board privat. |
| T04 | Dua capture identik memperbarui satu entri dengan count dan waktu terbaru. |
| T05 | Self-write ditekan, perubahan eksternal berikutnya tetap diterima pada fixture. Ownership token AppKit diverifikasi pada board privat. |
| T07 | Round trip native URL, TSV sebagai teks, RTF, dan HTML tabel pada board privat. Excel, Numbers, dan Sheets belum diuji. |
| T08 | Marker terlindungi, file/promise, item tak didukung, >10 item, sumber tak dikenal tanpa opt-in, dan snapshot tidak konsisten ditolak pada fixture. |
| T27 | Gagal menulis memberi status gagal, lalu retry memberi status sukses hanya setelah write selesai. |
| Regresi | Store v1 dengan seal dan record terenkripsi berhasil dimigrasikan ke v2. Sentinel mentah dan base64 tidak ditemukan pada fixture file store/sidecar. Keychain asli lulus. |

```sh
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase2 build
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase2 \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -maximum-test-execution-time-allowance 60 \
  -resultBundlePath .build/Phase2-Final.xcresult test
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase2 build
```

Gunakan path result bundle baru saat mengulang. Build Debug dan Release lulus. XCTest **27 lulus, 1 dilewati, 0 gagal**. Smoke popover lama dilewati untuk profil dengan consent tersimpan. Log berada di `.build/phase2-{debug,test,release}-final.log`.

### Cara mencoba dan batas verifikasi

1. Jalankan **ClipDesk > My Mac** di Xcode. Buka panel, izinkan riwayat, lalu tekan **Periksa izin clipboard**. Jika status belum dikonfirmasi, gunakan **Minta izin macOS**. Pada macOS 15.4+, mode capture hanya berjalan setelah izin **Always Allow** terdeteksi. Jika masih **Ask**, periksa pilihan ClipDesk di Pengaturan Sistem. Tombol permintaan hanya dipakai secara eksplisit. Mekanisme prompt/denial macOS belum diverifikasi melalui general pasteboard.
2. Dalam sesi uji dengan data sintetis, pilih **Izinkan sumber yang tidak dikenal** lalu **Mulai merekam untuk sesi ini**. Salin fixture baru. Teks yang sudah ada sebelum mulai, serta salinan saat jeda, tidak diimpor. Klik entri untuk menyalin kembali, lalu paste sendiri di aplikasi tujuan. Pilih **Jeda riwayat** atau **Cabut persetujuan** untuk menghentikan capture.
3. Siapkan verifikasi interaktif popover, aplikasi office, dan macOS 14. Pengujian fixture sudah cukup untuk meninjau implementasi Phase 2. Uji capture nyata menggunakan general pasteboard tetap menunggu sesi uji eksplisit.

[ADR 0003](adr/0003-clipboard-engine.md) mencatat batas 40 KiB per transaksi, kompromi atribusi sumber, dan pekerjaan kuota/retensi Phase 3. Implementasi sekarang menampilkan 30 item terbaru dan mendukung hapus per item atau seluruh riwayat. Pemilihan banyak item sekaligus belum ditambahkan.

## Phase 1 — Safe Foundation · Keychain terverifikasi

Pemeriksaan terakhir 5 Desember 2026 pada macOS 27.0.1, Xcode 27.2. Implementasi fondasi dan regresi fixture terverifikasi. Profil development resmi diterbitkan untuk bundle ID pemilik dan tes round trip Keychain asli lulus. Verifikasi visual build terbaru dan izin clipboard OS tetap dicatat terpisah.

### Perubahan

- `ClipDesk/Core/Security/{KeyStore,CryptoService}.swift` menambahkan Data Protection Keychain, pasangan kunci terpisah, AES-256-GCM, HMAC-SHA256, envelope dan AAD. Kunci hilang pada store lama, akses Keychain gagal, dan data korup menghasilkan status tertutup tanpa reset otomatis.
- `ClipDesk/Core/Persistence/LocalRepository.swift` menambahkan schema SwiftData v1 dan fondasi migrasi lokal, tanpa CloudKit. Repository menyimpan UUID dan ciphertext untuk payload kecil serta seal integritas awal. I/O store dan Keychain berjalan di luar main actor.
- `ClipDesk/App/{AppDelegate,AppCoordinator}.swift` dan `ClipDesk/Features/MenuBar/FoundationPanel.swift` menangani onboarding, persetujuan, pause persisten, status izin, retry storage, dan lifecycle. Panel memakai komponen SwiftUI serta material popover native. Tidak ada polling, prompt otomatis, atau akses ke payload general pasteboard.
- `ClipDesk/Core/Clipboard/PrivacyPolicy.swift` menambahkan aturan marker, blocklist Apple yang terverifikasi, injeksi ID tambahan, default tolak sumber tak dikenal, penolakan izin, serta heuristik untuk teks terbatas. Editor daftar, atribusi dan penerapan pada pipeline capture menunggu fase terkait.
- `ClipDesk.xcodeproj/project.pbxproj` mendaftarkan sumber dan tes baru serta strict concurrency. `ClipDeskTests/Unit/`, `ClipDeskTests/Integration/`, dan `ClipDeskTests/BootstrapTests.swift` memisahkan tes logika, integrasi, dan smoke test. Mock Keychain ada di target XCTest saja.
- Git lokal `main` sudah diinisialisasi. `git check-ignore` lulus untuk build, konfigurasi pengguna, file lingkungan, dan provisioning profile. Index kosong tanpa staging, commit, atau remote.

### Verifikasi

| Kriteria | Bukti |
|---|---|
| T01 | Consent default off, penyimpanan malas, opt-in dan pilihan koleksi saja persisten, lulus dengan fixture. Editor koleksi manual dijadwalkan Phase 4. |
| T02 | Host aksesori tanpa jendela utama, ikon terlihat oleh AppKit, aksi tombol buka/tutup panel lulus. Quit interaktif, VoiceOver, dan tampilan light/dark masih memerlukan smoke manual. |
| T09 | Marker terlindungi, pengecualian aplikasi, sumber tak dikenal dan heuristik sensitif lulus pada fixture. |
| T10 | Pause bertahan setelah relaunch, resume eksplisit, dan penghentian membatalkan persiapan storage. Baseline changeCount/replay baru dapat diuji dengan engine Phase 2. |
| T11 | Penolakan dan retry eksplisit lulus melalui fake. Prompt dan penolakan OS pada general pasteboard belum diuji. |
| T16 | Sentinel sintetis UTF-8/UTF-16LE tidak ditemukan di store atau sidecar termasuk WAL. Membuka ulang store berhasil. Cache, thumbnail, dan staging payload belum dibuat. |
| T17 | Envelope rusak, AAD salah, row ditamper, Keychain mock gagal, dan kunci hilang/salah ditolak. Tes membuktikan store lama tanpa kunci tetap utuh dan tidak meminta key baru. |
| Build dan audit | Debug dan Release arm64 lulus. Metadata Release min macOS 14.0, SDK 27.2. Signature valid. Release hanya memiliki entitlement App Sandbox. Debug biasa juga membawa entitlement debugger. XCTest host menerima pengecualian dari Xcode saat pengujian, terpisah dari build biasa. |
| XCTest | 21 PASS, 1 SKIP, 0 FAIL dari 22 kasus. Tes Keychain asli mengembalikan -34018. Smoke test awal gagal saat memakai status item kedua. Pengulangan memakai status item host asli dan lulus. |

Perintah yang dijalankan dari root project. Gunakan path result bundle baru untuk tes ulangan.

```sh
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase1Build build
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase1Build build
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/Phase1Test \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -maximum-test-execution-time-allowance 60 \
  -resultBundlePath .build/Phase1-Final.xcresult test
codesign --verify --strict .build/Phase1Build/Build/Products/Release/ClipDesk.app
codesign -d --entitlements - .build/Phase1Build/Build/Products/Release/ClipDesk.app
```

Log berada di `.build/phase1-{debug,release,test-final,development}.log`. Xcode perlu akses menjalankan compiler macro Swift dan menghubungi `testmanagerd` di luar sandbox sesi Codex. App Sandbox pada artefak tetap aktif.

### Signing Keychain dan cara mencoba

Percobaan awal provisioning gagal karena autentikasi akun Xcode (error 80). Percobaan berikutnya memakai automatic signing, Personal Team, dan bundle ID `com.syaifullohrohmat.clipdesk` yang dipilih pemilik. Xcode berhasil membuat profil dan membangun aplikasi setelah `PROVISIONING_PROFILE_REQUIRED=YES` diaktifkan. Debug dan Release kini membutuhkan profil. Target XCTest memakai Team yang sama karena library validation menolak test bundle ad hoc dengan Team ID berbeda. Release menolak entitlement debugger secara eksplisit.

Panel SwiftUI diperbarui untuk memisahkan kartu penyimpanan dari izin clipboard dan menampilkan pesan multi-baris. Coordinator meneruskan kode OSStatus Keychain ke panel. Mekanisme fail closed dan penyimpanan terenkripsi tetap berlaku.

Build Debug dan Release lokal lulus. Audit memastikan profil tertanam, App ID, App Sandbox, dan Hardened Runtime. Entitlement debugger pada Release bernilai false. XCTest bertanda tangan lulus 21 kasus termasuk Keychain asli. Smoke menu bar dilewati karena profil pengguna sudah memiliki consent. Percobaan memaksa profil onboarding melalui argumen XCTest mengganggu fixture UserDefaults dan gagal; override tersebut dihapus. Log sukses tersedia di `.build/panel-test-verified.log`, dan log Release terakhir di `.build/panel-release-verified.log`. [Apple TN3137](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)

Untuk mencoba panel terbaru, akhiri instance lama dari panel atau Xcode, pilih **ClipDesk > My Mac**, lalu tekan **Run**. Klik ikon ClipDesk dan periksa status **Penyimpanan terenkripsi siap**. Setelah menutup aplikasi, jalankan kembali untuk memeriksa store membuka ulang di build standalone.

### Checklist kesiapan Phase 2

- [x] Build, fixture crypto/store, consent, dan aturan privasi lulus.
- [x] Signing dan round trip Data Protection Keychain asli terverifikasi di host bertanda tangan.
- [ ] Verifikasi pembukaan ulang store dan tampilan panel terbaru pada aplikasi standalone.
- [ ] Verifikasi smoke interaktif dan izin OS dalam sesi yang disetujui, hanya dengan data sintetis. Kompatibilitas runtime macOS 14 dan pengukuran CPU/RAM masih belum diuji.
- [ ] Mulai Phase 2 hanya setelah mendapat instruksi. Pertahankan gate fail closed. Heuristik bisa melewatkan data sensitif dan sumber belum dapat diatribusikan dengan andal.

Lihat [ADR 0002](adr/0002-safe-foundation.md) untuk keputusan dan risiko penyimpanan.

## Phase 0 — Rekam verifikasi bootstrap

Phase 0 · Bootstrap selesai, dengan batas verifikasi API di bawah. Build terakhir 5 Desember 2026. Lihat [environment](ENVIRONMENT.md) untuk preflight.

| Pekerjaan | Status | Bukti |
|---|---|---|
| Preflight, project dan shared scheme | VERIFIED | Xcode 27.2, SDK 27.2, scheme ClipDesk, app target dan hosted XCTest |
| Build Debug dan Release arm64 | VERIFIED | Keduanya `BUILD SUCCEEDED`; Mach-O minimum 14.0, `LSUIElement` aktif, App Sandbox tersemat, tanpa entitlement jaringan |
| Git hygiene dan aturan kerja | VERIFIED | `.gitignore` diuji lewat repo sementara di `.build/`; project, shared scheme, dan sumber tes tetap terdeteksi. Repo project menunggu izin inisialisasi sesuai PRD §3.4. |
| Smoke menu bar (sebagian T02) | VERIFIED | Aktivasi aksesori, tanpa jendela utama saat startup, ikon ada, aksi tombol membuka panel, toggle menutup panel setelah animasi |
| Spike hotkey (sebagian T19) | VERIFIED | HIToolbox mendaftarkan dan melepas ⌘⇧V secara non-eksklusif dari host sandboxed |
| Spike pasteboard privat | VERIFIED | `changeCount` berubah dan fixture Unicode/newline round trip pada board sementara |
| Prompt, penolakan, dan retry general pasteboard (T11) | TODO | Belum dijalankan. Perlu sesi yang disetujui dengan fixture sintetis. |
| Data protection Keychain | BLOCKED | `SecItemAdd` mengembalikan `errSecMissingEntitlement` (−34018). XCTest mencatat skip. Perlu signing yang diprovisi. |

## Keputusan

- Swift 6.0 language mode dan arm64. Minimum 14.0 terbukti pada metadata artefak. Pengujian runtime menggunakan macOS 27.0.1.
- Bundle ID sementara `com.example.clipdesk`, signing lokal ad hoc untuk baseline. Artefak Release terverifikasi dengan entitlement App Sandbox. Entitlement debug `get-task-allow` hanya ada pada build Debug yang diaudit.
- Satu app dan satu target XCTest, tanpa paket eksternal. AppKit menangani lifecycle dan menu bar, SwiftUI merender panel. App hanya memasang status item saat startup, menunda instansiasi panel sampai dibuka, dan tidak menjalankan polling clipboard.
- Keputusan dan batas bukti integrasi dicatat di [ADR 0001](adr/0001-phase-0-native-spikes.md).

## Verifikasi aktual

```sh
plutil -lint ClipDesk.xcodeproj/project.pbxproj ClipDesk/ClipDesk.entitlements
xcodebuild -list -project ClipDesk.xcodeproj

xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk \
  -configuration Debug -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/DerivedData build

xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk \
  -configuration Debug -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/DerivedData -parallel-testing-enabled NO \
  -test-timeouts-enabled YES -maximum-test-execution-time-allowance 60 \
  -resultBundlePath .build/Phase0-Verified.xcresult test

xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/DerivedData build

app=.build/DerivedData/Build/Products/Release/ClipDesk.app
codesign --verify --strict --verbose=2 "$app"
codesign -d --entitlements - "$app"
xcrun vtool -show-build "$app/Contents/MacOS/ClipDesk"
```

- Build dan audit signature **PASS**. Metadata `Info.plist` dan Mach-O diperiksa dengan PlistBuddy, `file`, dan `vtool`.
- XCTest final **3 PASS, 1 SKIP, 0 FAIL**. Bukti di `.build/test-verified.log` dan `.build/Phase0-Verified.xcresult`. Untuk ulangan, gunakan path result bundle baru. Percobaan pertama terblokir oleh sandbox sesi Codex saat menghubungi `testmanagerd`. Percobaan berikutnya mengungkap dua asumsi tes yang dikoreksi dengan menunggu notifikasi penutupan popover dan menyiapkan isi board privat sebelum menulis fixture. Build app tetap memakai App Sandbox.
- Audit aturan ignore **PASS** untuk build, konfigurasi pengguna, dan contoh file lokal. Repo sementara berada di bawah direktori build yang diabaikan.

## Checklist Phase 1 saat diminta

- Pilih bundle ID stabil dan identitas signing bersama pemilik untuk menjalankan round trip Keychain dalam App Sandbox.
- Bangun fondasi menu bar dan lifecycle, onboarding, pause, privacy policy, serta encrypted store. Uji dengan fixture dan fake sesuai T01–T02, T09–T11, T16–T17. Capture nyata menunggu gate privacy, crypto, dan store.
- Lengkapi smoke interaktif menu bar termasuk quit. Uji general pasteboard hanya dalam sesi yang disetujui, dengan fixture sintetis. Validasi pengiriman serta konflik hotkey lintas aplikasi pada Phase 5, dan runtime macOS 14 sebelum klaim dukungan.

## 2026-12-08 · Kerja dan Santai

NetworkViews dan NetworkSwitcher kini menerima pasangan nama pintasan lokal, mempertahankan pintasan tunggal lama dan membuka konfigurasi internal jika belum diatur. Hanya nama yang dikirim. Xcode 27.2, SDK 27.2, `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` berhasil, 68 tes tanpa kegagalan. Fixture menguji dua URL berbeda, validasi dan pelepasan. Belum ada eksekutor jaringan aktual, verifikasi SSID, atau rollback nyata. Perlu keputusan izin otomasi eksternal dan profil tujuan sebelum uji langsung.

## 2026-12-08 · Sakelar Mode Kerja

Panel Assisted memakai satu sakelar permintaan ON/OFF. Pintasan tunggal tersedia di Settings. Build pertama gagal karena teks terselip di AppDelegate, dikoreksi. Ulang `xcodebuild -scheme ClipDesk -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test` lulus 68 tes termasuk arah sakelar dengan URL tiruan. Pembukaan URL tidak memverifikasi keberadaan pintasan. Otomasi nyata dan pengujian dua profil masih menunggu izin dan konfigurasi.

## 2026-12-08 · Audit Network Switcher

Laporan di [NETWORK_SWITCHER_DEBUG_REPORT.md](NETWORK_SWITCHER_DEBUG_REPORT.md) memetakan jalur Debug dan Release, izin, UI, backup dan rollback. Ditambahkan Unified Logging terfilter dan tiga tes fixture. Baseline XCTest lulus 68 tes. Pengulangan lulus 71 setelah koreksi assertion penghitungan write pada fixture. Build Release dan `codesign --verify --strict` lulus dengan akses trust store host. Perintah dan artefak dicatat di laporan. Simulasi dan hasil handoff diverifikasi. Perpindahan Wi-Fi/proxy aktual belum diuji.

## 2026-12-08 · Refaktor Proxy Switcher

Runtime Network Switcher diganti dengan pembacaan proxy HTTP/HTTPS native di layanan primer. Panel dan Settings memakai status dari SystemConfiguration. Backend tulis menunggu evaluasi otorisasi serta persetujuan atas capability dan profil uji. Regresi lulus 67 tes, termasuk pembacaan dari host aplikasi bertanda tangan. Build Release universal dan verifikasi tanda tangan lulus. Perintah, hasil, batas, dan rancangan otorisasi dicatat di [PROXY_SWITCHER_IMPLEMENTATION.md](PROXY_SWITCHER_IMPLEMENTATION.md).

## 2026-12-08 · Pemeriksaan tombol Proxy Switcher dan target Xcode

Sakelar baca-saja di footer diganti dengan tombol Atur… menuju Settings Proxy Switcher. Status HTTP/HTTPS tetap berasal dari SystemConfiguration. Build baru mengompilasi ProxySwitcher.swift dan ProxyViews.swift melalui grup sinkron target ClipDesk. `xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -derivedDataPath .build/ProxySwitcherCheck/UpdatedDerivedData -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO -resultBundlePath .build/ProxySwitcherCheck/Updated.xcresult test` lulus 67 XCTest. Penulisan otomatis tetap menunggu backend terotorisasi.

## 2026-12-08 · Perombakan UI ringkas, tombol kopi Mode Kerja, & Mode Penuh · PARTIAL

Tampilan popover dan ruang kerja dirapikan agar daftar riwayat dan koleksi mendapat ruang vertikal lebih lega:

- **Kontrol rekaman & pencarian satu baris** (`ClipDesk/Features/Workspace/WorkspacePanel.swift`): kontrol perekaman dipindah ke tombol ikon ringkas (`RecordingControlButton`) dengan popover kontrol, bersebelahan kiri-kanan dengan ikon pencarian yang membesar halus ke kiri saat diaktifkan (`⌘F` / klik, menutup via `Esc` atau `×`).
- **Bar aksi bawah satu baris & hapus 1 item** (`WorkspacePanel.swift`, `ProxyViews.swift`, `SettingsPanel.swift`): tombol **Salin**, **Hapus 1 item** (ikon sampah hanya menghapus 1 item terpilih, sedangkan *Hapus semua riwayat* tetap aman di **Pengaturan → Penyimpanan**), **Lihat lagi** (ikon), dan tombol **Mode Kerja** bergaya ikon kopi (`cup.and.saucer` / `cup.and.saucer.fill` dengan efek pantulan SF Symbol dan pendar hijau/jingga sesuai `accessibilityReduceMotion`) digabung dalam satu baris ringkas.
- **Mode Penuh (`ExpandedWorkspaceWindow.swift`, `AppDelegate.swift`, `AppCoordinator.swift`)**: tombol di header membuka jendela mengambang yang lebih luas (grid multi-kolom + panel pratinjau langsung di kanan) dengan animasi masuk/keluar skala dan opasitas ala macOS yang menghormati Reduce Motion. `AppCoordinator` mempertahankan `workspaceRepository` ketika popover menutup dan jendela Mode Penuh aktif.
- **Verifikasi aktual:**
  - `xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO -resultBundlePath .build/CompactExpandedUI3.xcresult test`: **77 lulus, 0 gagal, 0 dilewati** (termasuk `CoordinatorTests.testExpandedWindowMaintainsRepositoryWhenPopoverClosesAndDeletesSingleItem`, layout popover, dan kedua tes Keychain nyata).
  - Build Release dan verifikasi tanda tangan diperiksa terpisah; tampilan visual, animasi Mode Penuh, dan interaksi klik langsung menunggu uji pemilik.

## 2026-12-08 · Helper XPC tanpa sidik jari berulang & deteksi SAT_WIFI · PARTIAL

Penambahan penyempurnaan Mode Kerja agar pergantian proxy dapat berjalan 1-klik tanpa sidik jari berulang melalui helper latar belakang `SMAppService.daemon` (dengan fallback otomatis ke Touch ID), deteksi Wi-Fi kantor (`SAT_WIFI`) opt-in, editor server/port opsional, ringkasan pengecualian (`ExceptionsList`), serta tooltip status di menu bar.

- `ClipDeskProxyHelper/` & `ClipDesk.xcodeproj`: menambah target executable `ClipDeskProxyHelper` (`ProxyHelperProtocol.swift`, `ProxyHelperMain.swift`, `com.syaifullohrohmat.clipdesk.proxyhelper.plist`) yang dibundel di `Contents/MacOS/` dan `Contents/Library/LaunchDaemons/`, memvalidasi signature XPC klien (`com.syaifullohrohmat.clipdesk`, `K24Y8VJ2X8`), serta menulis kunci `NSLocationUsageDescription` & `NSLocationWhenInUseUsageDescription`.
- `ClipDesk/Features/ProxySwitcher/WiFiContext.swift`: menambah pembacaan status Lokasi (`CLLocationManager`) dan SSID (`CWWiFiClient`) opt-in, pemantauan perubahan Wi-Fi/path ringan (`NWPathMonitor` + `CWEventDelegate`) saat modul aktif, serta evaluator mismatch `SAT_WIFI`.
- `ClipDesk/Features/ProxySwitcher/ProxySwitcher.swift`, `ProxyViews.swift`, & `AppDelegate.swift`: menambah `SystemProxyHelperManager` (XPC helper + fallback otomatis `SCPreferencesCreateWithAuthorization`), `updateEndpoints`, `exceptionsCount`, kontrol aktivasi helper & deteksi `SAT_WIFI` di Settings, serta tooltip menu bar.
- **Verifikasi aktual:**
  - `xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO -resultBundlePath .build/ProxyHelperWiFi3.xcresult test`: **76 lulus, 0 gagal, 0 dilewati** (`.build/ProxyHelperWiFi3.xcresult`), termasuk kedua tes Data Protection Keychain nyata, layout `336×368`, evaluasi `SAT_WIFI`, registrasi helper mock, dan editor endpoint.
  - `xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' build` lulus (`BUILD SUCCEEDED`), `codesign --verify --strict --deep --verbose=2` lulus untuk app & `ClipDeskProxyHelper`.
- **Belum terverifikasi:** Persetujuan 1x `ClipDeskProxyHelper` di Pengaturan Sistem (termasuk saat dipasang di `/Applications/ClipDesk.app`) untuk memastikan eksekusi root helper tanpa Touch ID dengan Personal Team `K24Y8VJ2X8`, izin Lokasi nyata, dan verifikasi `SAT_WIFI` di kantor.

## 2026-12-08 · Jalur tulis berotorisasi Proxy Switcher (build pribadi) · PARTIAL

Atas persetujuan pemilik untuk build pribadi lokal, implementasi Proxy Switcher menambahkan sakelar **Mode Kerja** ON/OFF untuk mengaktifkan/menonaktifkan flag `HTTPEnable` & `HTTPSEnable` via `AuthorizationCreate` + `SCPreferencesCreateWithAuthorization`. Spike sebelumnya membuktikan Apple tidak mendukung daemon unsandboxed dari main app sandboxed, sedangkan Data Protection Keychain (`kSecUseDataProtectionKeychain`) berjalan normal dengan profil provisioning `K24Y8VJ2X8` tanpa `com.apple.security.app-sandbox`. [ADR 0009](adr/0009-proxy-switcher-authorization.md) dan [PROXY_SWITCHER_IMPLEMENTATION.md](PROXY_SWITCHER_IMPLEMENTATION.md).

- `ClipDesk/Features/ProxySwitcher/ProxySwitcher.swift` & `ProxyViews.swift`: menambah `ProxyEndpoint`, `ProxySnapshot`, `ProxyConfigurationPatch`, `SystemProxyBackend` (pre-check kelengkapan host/port saat ON, kunci `SCPreferences`, ubah 2 flag sambil menjaga kunci lain, verifikasi ulang, rollback bersyarat), penanganan `invalidate(reason: .panelClosed)` agar dialog Touch ID tidak membatalkan write yang berjalan, serta UI sakelar Mode Kerja dan ringkasan endpoint di Pengaturan.
- `ClipDesk/Core/Persistence/LegacySandboxMigration.swift` & `AppDelegate.swift`: menambah migrasi satu kali non-destruktif untuk store terenkripsi dan preferensi dari kontainer sandbox lama ke `~/Library/Application Support/ClipDesk/Store` agar data lama tetap utuh.
- `ClipDeskTests/Integration/SystemIntegrationTests.swift`, `BootstrapTests.swift`, & `RepositoryTests.swift`: menambah 6 tes (patch, endpoint validation, rollback guard, mock lifecycle/auth-cancel/conflict/rollback/recovery/SecurityAgent focus loss, serta migrasi kontainer); memperbaiki pembandingan `standardizedFileURL` di `RepositoryTests` dan memperluas tes layout footer `336×368` untuk seluruh status baru.
- **Verifikasi aktual:**
  - `xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO -resultBundlePath .build/ProxyWriteFinal2.xcresult test`: **71 lulus, 2 gagal** (`BootstrapTests.testDataProtectionKeychainRoundTrip` dan `SystemIntegrationTests.testRealKeychainDeletionUsesOnlyItsFixtureAccount` gagal dengan `errSecInteractionNotAllowed = -25308` karena layar Mac terkunci `shield(2001)` selama eksekusi; pada run sebelumnya `.build/ProxyWriteVerify4.xcresult` dengan entitlement identik saat layar terbuka, kedua tes Keychain tersebut lulus 72/73 dan hanya `RepositoryTests.testEncryptionAtRestAndReopen` yang gagal sebelum perbaikan `standardizedFileURL`).
  - `xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' build` lulus (`BUILD SUCCEEDED`), `codesign --verify --strict` lulus, `get-task-allow=false`, dan `nm -u` memuat simbol `Authorization*` dan `SCPreferencesCreateWithAuthorization`.
- **Belum terverifikasi / langkah berikutnya:** Buka kunci layar Mac lalu jalankan ulang suite XCTest agar 73/73 lulus penuh, tutup `ClipDesk.app` lama dan jalankan build baru untuk memverifikasi migrasi data lama + klik sakelar Mode Kerja nyata (Touch ID/kata sandi & perubahan HTTP/HTTPS di Pengaturan Sistem), serta uji konteks Wi-Fi `SAT_WIFI` saat sudah kembali ke kantor.

## 2026-12-09 · Navigasi grid 2D, Pratinjau Spasi, perbaikan animasi, build Release & pemasangan · PARTIAL

Penyelesaian peningkatan navigasi keyboard, pratinjau cepat, kehalusan animasi, pengemasan/pemasangan aplikasi lokal, serta sinkronisasi ke GitHub:

- **Navigasi panah 2D & fokus otomatis (`ClipDesk/Features/Workspace/WorkspacePanel.swift`, `ClipDeskTests/Integration/WorkspaceTests.swift`)**:
  - Menambah `WorkspaceGridNavigation` (`columnCount` & `nextIndex` untuk arah `.left`, `.right`, `.up`, `.down`) agar tombol panah otomatis menyesuaikan jumlah kolom aktif baik pada popover 2 kolom maupun jendela Mode Penuh multi-kolom.
  - Fokus keyboard daftar (`listFocused`) otomatis diarahkan saat panel dibuka, tab diganti, atau pemuatan selesai, serta menonaktifkan fokus tombol kartu individual (`.focusable(false)`) agar panah tidak berpindah fokus ke tombol kartu.
- **Pratinjau cepat dengan tombol Spasi (`WorkspacePanel.swift`)**:
  - Menekan `Spasi` saat item terpilih membuka `quickPreviewView` penuh (baik di popover maupun di Mode Penuh), dan menekan `Spasi` atau `Esc` mengembalikan ke daftar sambil memulihkan fokus ke daftar (`Enter` tetap menyalin/tempel langsung).
- **Perbaikan animasi & perbaikan kompilasi (`ExpandedWorkspaceWindow.swift`, `WorkspacePanel.swift`, `AppDelegate.swift`)**:
  - Mengganti transform layer `contentView` di `ExpandedWorkspaceWindowController` dengan animasi `NSWindow` (`NSAnimationContext` `allowsImplicitAnimation = true` untuk frame + `alphaValue` dengan kurva expo-out `0.26s` saat masuk dan ease-in `0.19s` saat keluar, menjaga `restoreFrame`, dan membatalkan animasi usang via `animationGeneration`), serta transisi pergantian tab `ExpandedWorkspaceView`.
  - Menambah animasi halus pada kartu `resultRow` (hover, seleksi, bayangan lembut, gulir `ScrollViewReader`), panel `expandedDetailPane`, dan transisi `quickPreviewView`, seluruhnya tetap menghormati `accessibilityReduceMotion` / `accessibilityDisplayShouldReduceMotion`.
  - Membersihkan salah ketik pada `ClipDesk/App/AppDelegate.swift` baris 42.
- **Verifikasi aktual:**
  - `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO -resultBundlePath .build/FinalAnimUI2.xcresult test`: **78 lulus, 0 gagal, 0 dilewati** (`.build/FinalAnimUI2.xcresult`), termasuk `testGridNavigationAdaptsToColumnCountAcrossAllDirections` dan kedua tes Data Protection Keychain nyata.
  - `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' build`: **BUILD SUCCEEDED** (universal `arm64 + x86_64`).
  - `codesign --verify --strict --deep --verbose=2` lulus untuk `.build/ProxyWriteDerivedData/Build/Products/Release/ClipDesk.app` maupun `/Applications/ClipDesk.app` (mencakup embedded `ClipDeskProxyHelper`, `get-task-allow=false`, tim `K24Y8VJ2X8`).
  - Bundel terpasang di `/Applications/ClipDesk.app` dan arsip distribusi lokal tersimpan di `.build/ClipDesk-0.1.0-Release.zip`.
- **Belum terverifikasi langsung:** Uji interaksi visual langsung (kehalusan animasi jendela Mode Penuh, pratinjau Spasi, dan navigasi grid 2D pada aplikasi terpasang), persetujuan 1x `ClipDeskProxyHelper` di Pengaturan Sistem → Login Items, serta uji Wi-Fi `SAT_WIFI` di jaringan kantor.

## 2026-12-09 · Perpindahan Wi-Fi otomatis SAT Guest ↔ SAT_WIFI saat Mode Kerja ON/OFF · PARTIAL

Menambahkan perpindahan jaringan Wi-Fi otomatis ke `SAT_WIFI` saat Mode Kerja diaktifkan dan kembali ke `SAT Guest` saat Mode Kerja dimatikan (bila sedang terhubung/berada dalam jangkauan Wi-Fi kantor), tanpa menyimpan atau mencatat kata sandi dan tanpa mengganggu Wi-Fi di luar kantor:

- **Diagnosis & Perbaikan 802.1X Enterprise (`WiFiContext.swift`)**:
  - Inspeksi langsung pada lingkungan kantor menunjukkan baik `SAT_WIFI` maupun `SAT Guest` memakai autentikasi **WPA2 Enterprise (802.1X)** dengan item kredensial tersimpan di User Keychain (`com.apple.network.eap.user.item.wlan.ssid.<SSID>`). Memanggil `networksetup -setairportnetwork` gagal pada jaringan 802.1X dan sempat menjatuhkan koneksi Wi-Fi aktif.
  - Mengganti pemindaian agar memakai `CWInterface.scanForNetworks(withName: nil, includeHidden: false)` dengan pengurutan RSSI terkuat (dengan fallback `withName:includeHidden:true`), lalu memisahkan jalur berdasarkan tipe keamanan:
    - Jaringan **Enterprise (802.1X)** tidak pernah dikirim ke `networksetup`; asosiasi memakai API publik `CWInterface.associate(toEnterpriseNetwork:identity:username:password:)` dengan pembacaan ephemereal `CWKeychainCopyWiFiEAPIdentity` / `CWKeychainFindWiFiEAPUsernameAndPassword` (fallback `SecItemCopyMatching` untuk service `com.apple.network.eap.user.item.wlan.ssid.<SSID>`) secara lokal dalam memori saja.
    - Jaringan **Open** / **Personal (PSK)** tetap memakai CoreWLAN (`CWKeychainFindWiFiPassword`) dengan fallback helper/`networksetup`.
- **`ClipDeskProxyHelper` (`ProxyHelperProtocol.swift`, `ProxyHelperMain.swift`) & `ProxySwitcher.swift`**:
  - Menambah metode XPC tervalidasi `switchWiFiNetwork(interfaceName:ssid:)` untuk jalur Personal/non-Enterprise, state `isSwitchingWiFi` pada `ProxySwitcher.isBusy` agar refresh monitor jaringan tidak menimpa status selama transisi DHCP, serta penanganan `keychainAccessRequired` dan `associationFailed`.
  - Menghubungkan `setWorkMode(_:)` agar otomatis pindah ke `officeSSID` (`SAT_WIFI`) saat Mode Kerja ON dan ke `guestSSID` (`SAT Guest`, opsional) saat Mode Kerja OFF bila sedang berada di jaringan kantor dan `autoSwitchWiFi` aktif.
- **`ProxyViews.swift` & `SystemIntegrationTests.swift`**:
  - Menambah toggle perpindahan Wi-Fi otomatis, field `guestSSID` opsional, tombol **Sambungkan ke `SAT_WIFI`**, dan pintasan menu konteks tombol kopi; menambah `testWorkModeAutomaticallySwitchesBetweenOfficeAndGuestWiFi` dan `testWorkModeHandlesKeychainAccessRequiredAndAssociationFailure`.
- **Verifikasi aktual:**
  - `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO -resultBundlePath .build/EnterpriseWiFiFix.xcresult test`: **80 lulus, 0 gagal, 0 dilewati** (`.build/EnterpriseWiFiFix.xcresult`).
  - `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' build`: **BUILD SUCCEEDED**.
  - `codesign --verify --strict --deep --verbose=2` lulus untuk Release `.app` dan `/Applications/ClipDesk.app`; arsip distribusi diperbarui di `.build/ClipDesk-0.1.0-Release.zip`.
- **Belum terverifikasi langsung:** Uji asosiasi 802.1X Enterprise nyata (`SAT Guest` ↔ `SAT_WIFI`) beserta persetujuan 1x Keychain **"Always Allow"** di aplikasi Release `/Applications/ClipDesk.app` setelah pengguna me-relaunch proses yang sedang berjalan (PID `36670`).

## 2026-12-09 · Perbaikan crash `CFRetain(NULL)` CoreWLAN, percepatan pemindaian Wi-Fi, & pengingat Helper/Lokasi · PARTIAL

Investigasi laporan crash macOS (`ClipDesk-2026-12-09-081544*.ips` dan `082924.ips`) serta status LaunchServices (`sfltool dumpbtm`, `ps aux`):

- **Akar masalah yang ditemukan:**
  1. **Crash `SIGTRAP` (`*** CFRetain() called with NULL ***` di `EAPOLClientItemIDCreateWithWLANSSID`)**: ketika `/Applications/ClipDesk.app` belum memiliki izin Layanan Lokasi, CoreWLAN menyensor `CWNetwork.ssid` dan `CWNetwork.ssidData` menjadi `nil`. Pemindaian fallback menerima `$0.ssid == nil`, sehingga `associate(toEnterpriseNetwork:)` menerima `ssidData == NULL` dari `CWNetwork` dan langsung crash setelah pengguna memasukkan kata sandi Keychain.
  2. **Touch ID berulang & proses duplikat:** `ClipDeskProxyHelper` belum diaktifkan oleh pengguna dari Pengaturan (`sfltool dumpbtm` hanya mencatat `app` login item lama), setiap crash menghilangkan sesi otorisasi di memori sehingga Touch ID muncul ulang, dan proses aktif PID `38004` ternyata berjalan dari build Debug lama `DerivedData` (5 Des) alih-alih `/Applications/ClipDesk.app`.
  3. **Proses lambat:** pemindaian penuh semua kanal (`scanForNetworks(withName: nil)`) dijalankan lebih dahulu sebelum probe terarah, dan `waitForAssociation` menunggu hingga 6–8 detik.
- **Perbaikan (`WiFiContext.swift`, `ProxySwitcher.swift`, `ProxyViews.swift`, `SystemIntegrationTests.swift`):**
  - `connectToNetwork(ssid:)` kini meminta izin Lokasi (`requestWhenInUseAuthorization`) jika masih `.notDetermined`, mengembalikan `.locationRequired` secara aman bila belum diizinkan, serta mewajibkan `network.ssid == target && network.ssidData != nil` agar `CFRetain(NULL)` tidak pernah terjadi.
  - `findBestNetwork` memakai directed scan cepat (`scanForNetworks(withName: target)`) terlebih dahulu dengan fallback full scan bila diperlukan, dan `waitForAssociation` selesai secepat `ssid == target && serviceActive()`.
  - `ProxyViews.swift` memindahkan `helperSection` ke bagian atas Pengaturan Mode Kerja saat helper belum aktif, menambah pintasan *"Aktifkan Mode Tanpa Sidik Jari…"* pada menu klik kanan ikon kopi, serta tombol langsung *"Buka Pengaturan Layanan Lokasi"* bila izin Lokasi ditolak.
  - Menambah asersi `.locationRequired` pada `testWorkModeHandlesKeychainAccessRequiredAndAssociationFailure`.
- **Verifikasi aktual:**
  - `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO -resultBundlePath .build/LocationTimeoutFix.xcresult test`: **80 lulus, 0 gagal, 0 dilewati** (`.build/LocationTimeoutFix.xcresult`).
  - `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' build`: **BUILD SUCCEEDED**.
  - `codesign --verify --strict --deep --verbose=2` lulus untuk Release `.app` dan `/Applications/ClipDesk.app`; arsip `.build/ClipDesk-0.1.0-Release.zip` diperbarui.
- **Temuan pembaruan lanjutan (10:53):**
  - Menambah timeout 20 detik + aktivasi app pada `LocationPermissionRequester` (`WiFiContext.swift`) agar permintaan izin Lokasi pada app menu bar tidak pernah menggantung.
  - Menambah `attemptAutoRegisterHelperIfInstalled()` 1x saat berjalan dari `/Applications/` serta menampilkan kode error `SMAppService.daemon` asli bila macOS menolak registrasi LaunchDaemon tanpa notarisasi Developer ID (mengonfirmasi aturan `authenticate-admin-nonshared` pada `system.services.systemconfiguration.network`).
- **Belum terverifikasi langsung:** Uji klik Mode Kerja langsung di `/Applications/ClipDesk.app` (setelah menutup proses `PID 38546` dari build `DerivedData` 8 Des 22:23), apakah `SMAppService.daemon` masuk ke `requiresApproval`/`enabled` dengan Personal Team pada macOS 27.0.1, dan asosiasi 802.1X `SAT_WIFI` + *Always Allow* Keychain.

## 2026-12-12 · Helper Sistem `/Library/LaunchDaemons`, Diagnostik Wi-Fi/Helper, perbaikan UX & kebersihan cache · PARTIAL

Pelaksanaan paket perbaikan **1 + 2A + 3** atas persetujuan pemilik:

- **1. Helper Sistem tanpa sidik jari berulang ([ProxyHelperProtocol.swift](../ClipDeskProxyHelper/ProxyHelperProtocol.swift), [ProxySwitcher.swift](../ClipDesk/Features/ProxySwitcher/ProxySwitcher.swift), [scripts/install-proxy-helper.sh](../scripts/install-proxy-helper.sh), [ADR 0009](adr/0009-proxy-switcher-authorization.md)):**
  - Menambah dukungan deteksi dan pemasangan/penghapusan satu kali `ClipDeskProxyHelper` ke `/Library/PrivilegedHelperTools/com.syaifullohrohmat.clipdesk.proxyhelper` (`root:wheel` `0755`) + `/Library/LaunchDaemons/com.syaifullohrohmat.clipdesk.proxyhelper.plist` (`root:wheel` `0644`), baik lewat tombol 1-klik **"Pasang Helper Sistem (1x Admin)"** di Pengaturan maupun lewat script `sudo scripts/install-proxy-helper.sh` (termasuk `--uninstall`), serta XPC `ping()` untuk memverifikasi konektivitas helper.
- **2A. Panel Diagnostik Wi-Fi & Helper ([WiFiContext.swift](../ClipDesk/Features/ProxySwitcher/WiFiContext.swift), [ProxyViews.swift](../ClipDesk/Features/ProxySwitcher/ProxyViews.swift)):**
  - Menambah `WiFiDiagnosticReport` dan `diagnose(targetSSID:)` (non-interaktif, tanpa menampilkan atau mencatat kredensial) serta `DisclosureGroup("Diagnostik Wi-Fi & Helper")` di Pengaturan → Proxy Switcher yang menampilkan lokasi bundel aktif, status XPC Helper, status Layanan Lokasi OS & izin ClipDesk, antarmuka/SSID aktif, deteksi & tipe keamanan target `SAT_WIFI`, keberadaan metadata profil EAP Keychain, serta pintasan langsung ke **Layanan Lokasi** dan **Wi-Fi macOS**.
- **3. Perbaikan bug aplikasi & kebersihan lingkungan ([AppDelegate.swift](../ClipDesk/App/AppDelegate.swift), [DirectPaste.swift](../ClipDesk/Core/System/DirectPaste.swift), [SettingsPanel.swift](../ClipDesk/Features/Settings/SettingsPanel.swift), [WorkspacePanel.swift](../ClipDesk/Features/Workspace/WorkspacePanel.swift)):**
  - Menghapus `proxy.invalidate()` dari `popoverDidClose` agar status proxy/Wi-Fi tidak hilang saat berpindah ke jendela Mode Penuh atau menutup popover (tetap membatalkan sesi otorisasi pada `suspendCapture` & `applicationWillTerminate`).
  - Memperpanjang batas tunggu kembalinya fokus pada `DirectPaste.deliverAfterClosingPanel()` dari `240ms` (`4 × 60ms`) menjadi `600ms` (`10 × 60ms`).
  - Menambah penjelasan teks saat toggle *"Simpan gambar"* terkunci selama perekaman aktif, menambah `.contextMenu` pada seluruh area kartu riwayat/koleksi, serta menjaga fokus keyboard daftar saat mengganti filter/folder.
  - Membersihkan folder `DerivedData` lama (`ClipDesk-dapswzgrigqcnucadictuxihmqpn`), membatalkan registrasi bundel `.build` di LaunchServices, dan membersihkan domain `UserDefaults` sisa tes (`clipdesk.test.*`, `clipdesk.audit.*`).
- **Verifikasi aktual:**
  - `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO -resultBundlePath .build/HelperDiagPolish2.xcresult test`: **81 lulus, 0 gagal, 0 dilewati** (`.build/HelperDiagPolish2.xcresult`, termasuk `testSystemHelperInstallUninstallAndDiagnostics`).
  - `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk -configuration Release -derivedDataPath .build/ProxyWriteDerivedData -destination 'platform=macOS,arch=arm64' build`: **BUILD SUCCEEDED**.
  - `codesign --verify --strict --deep --verbose=2` lulus untuk Release `.app` dan `/Applications/ClipDesk.app`; arsip `.build/ClipDesk-0.1.0-Release.zip` diperbarui.
- **Belum terverifikasi langsung:** Pemasangan 1x Helper Sistem (`/Library/LaunchDaemons/`) dengan izin admin oleh pemilik setelah relaunch `/Applications/ClipDesk.app` (menggantikan proses PID `676` sebelumnya) serta uji langsung hasil panel Diagnostik untuk `SAT_WIFI`.
