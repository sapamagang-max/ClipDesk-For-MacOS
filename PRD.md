# ClipDesk — Product Requirements Document (PRD)

**Versi:** 1.0 · **Tanggal:** 5 Desember 2026<br>
**Status:** Spesifikasi awal siap implementasi, bukan aplikasi yang telah diuji<br>
**Platform:** Native macOS · **Target pengguna:** Karyawan Head Office dan pekerja administrasi<br>
**Metode pengembangan:** AI-assisted development / Vibe Coding menggunakan Codex dan Xcode<br>
**Bahasa UI awal:** Indonesia; arsitektur siap lokalisasi Inggris<br>
**Nama produk:** ClipDesk (nama kerja, dapat diganti sebelum distribusi)

> Dokumen ini adalah sumber kebenaran produk. Jangan menambahkan fitur, dependency, layanan cloud, izin sistem, atau perubahan keamanan di luar ruang lingkup tanpa alasan dan persetujuan pemilik. Prioritaskan aplikasi yang kecil, ringan, aman, dan benar-benar dapat dipakai daripada banyak fitur yang belum stabil.

## Daftar isi

1. [Ringkasan dan keputusan](#1-ringkasan-dan-keputusan)
2. [Tujuan dan ruang lingkup](#2-tujuan-dan-ruang-lingkup)
3. [Lingkungan pengembangan](#3-lingkungan-pengembangan)
4. [Technology stack](#4-technology-stack)
5. [Pengguna dan alur kerja](#5-pengguna-dan-alur-kerja)
6. [Spesifikasi fungsional](#6-spesifikasi-fungsional)
7. [UIUX dan design system](#7-uiux-dan-design-system)
8. [Arsitektur teknis](#8-arsitektur-teknis)
9. [Model data dan storage](#9-model-data-dan-storage)
10. [Mesin clipboard](#10-mesin-clipboard)
11. [Keamanan dan privasi](#11-keamanan-dan-privasi)
12. [Performa dan batas sumber daya](#12-performa-dan-batas-sumber-daya)
13. [Konfigurasi dan error handling](#13-konfigurasi-dan-error-handling)
14. [Testing dan acceptance criteria](#14-testing-dan-acceptance-criteria)
15. [Tahapan implementasi](#15-tahapan-implementasi)
16. [Build dan distribusi](#16-build-dan-distribusi)
17. [Instruksi pengembangan Codex](#17-instruksi-pengembangan-codex)
18. [Risiko dan keputusan terbuka](#18-risiko-dan-keputusan-terbuka)
19. [Referensi teknis](#19-referensi-teknis)

---

## 1. Ringkasan dan keputusan

ClipDesk adalah aplikasi menu bar macOS yang mencatat riwayat salinan teks dan gambar, serta menyediakan ruang penyimpanan informasi penting yang dapat diatur pengguna. Aplikasi berjalan di sesi pengguna, tidak membutuhkan server, tidak membuka jendela utama saat startup, dan dapat diakses dengan satu klik atau shortcut.

**Prinsip produk:** Copy → Find → Reuse. Pengguna harus dapat menemukan dan menyalin kembali informasi tanpa meninggalkan pekerjaan lebih lama dari yang diperlukan.

| Keputusan | Spesifikasi awal |
|---|---|
| Platform | Native macOS; bukan web wrapper |
| Pengembangan | MacBook Air M2 (Apple Silicon), Swift 6, Xcode, Codex |
| UI | SwiftUI + AppKit; native, Liquid Glass jika tersedia |
| Deployment target usulan | macOS 14.0; validasi dukungan toolchain pada fase 0 |
| Distribusi awal | Build lokal arm64; universal build jika dibutuhkan dan diuji |
| Database | SwiftData, lokal, tanpa CloudKit |
| File | Application Support dalam app container |
| Keamanan | App Sandbox; enkripsi payload dengan CryptoKit dan kunci Keychain |
| Internet | Tidak dibutuhkan, tidak ada telemetry atau API eksternal |
| Akun | Tidak ada akun ClipDesk; penyimpanan per akun macOS |
| Capture | Opt-in, indikator status dan tombol pause |
| Retensi riwayat | 7 hari, 500 MB, maksimum 2.000 item, dapat diatur |
| Koleksi permanen | Tidak terkena auto-delete riwayat; kuota terpisah |
| Paste | V1 default salin manual. Opsi paste langsung tersedia setelah opt-in dan izin pengiriman event macOS. |

Keputusan teknologi, nama, kuota dan shortcut merupakan rekomendasi PRD, belum persetujuan kebijakan perusahaan. Implementasi harus bisa mengubah konfigurasi tanpa mengganti arsitektur.

## 2. Tujuan dan ruang lingkup

### 2.1 Masalah

- Clipboard bawaan umumnya berorientasi pada isi terakhir sehingga informasi sebelumnya mudah tertimpa.
- Karyawan sering berulang kali mengambil template WhatsApp, email, link dashboard, kode toko, angka, potongan tabel dan screenshot.
- Menyimpan semua itu dalam catatan terpisah memperlambat pekerjaan dan membuat data sulit dicari.
- Clipboard manager yang tidak aman dapat menyimpan password, OTP, data pelanggan atau informasi perusahaan tanpa disadari.

### 2.2 Tujuan dan indikator keberhasilan

- Menemukan item yang sudah disalin dalam beberapa detik melalui pencarian atau navigasi keyboard.
- Menyalin item dari menu bar dalam maksimal tiga tindakan umum (buka, pilih, salin).
- Memisahkan riwayat sementara dari catatan yang sengaja disimpan.
- Berfungsi offline penuh dan tidak mengirim isi clipboard ke layanan eksternal.
- Tidak mengganggu aplikasi lain, baterai, atau kinerja MacBook Air M2 secara signifikan.
- Semua fitur P0 harus memenuhi pengujian penerimaan sebelum menggunakan data nyata.

#### Proxy Switcher macOS

Modul opsional ini menggantikan ruang lingkup Network Switcher. ClipDesk tetap memakai panel menu bar, Settings, dan target yang sama. Panel menampilkan status konfigurasi HTTP dan HTTPS pada layanan jaringan primer untuk Network Location saat ini. Jika layanan primer ambigu, statusnya belum diketahui. Pembacaan memakai API SystemConfiguration lokal dan dilakukan saat panel dibuka atau pengguna memeriksa ulang.

Setelah jalur tulis yang terotorisasi lolos pengujian, satu sakelar mengubah kedua flag pada layanan uji yang diizinkan. ON mengaktifkan HTTP dan HTTPS. OFF menonaktifkan keduanya. Status hanya berasal dari pembacaan ulang sistem. Gunakan status aktif, nonaktif, campuran, sedang diproses/menerapkan, tidak diketahui, memerlukan izin, pemulihan, dan gagal. Sebelum jalur tulis tersedia, panel hanya menampilkan status dan Settings menyediakan akses ke Pengaturan Sistem.

Perubahan hanya boleh menyentuh dua flag proxy (`HTTPEnable` dan `HTTPSEnable`) dan tidak mengaktifkan proxy apabila server/port HTTP atau HTTPS belum lengkap. Pertahankan hostname, port, autentikasi, daftar pengecualian, PAC, DNS, dan TCP/IP. Perpindahan Wi-Fi (`SAT_WIFI`), pengaturan 802.1X, Apple Shortcuts, serta backend simulasi produksi keluar dari cakupan tahap ini. Atas persetujuan pemilik untuk build pribadi lokal, App Sandbox dilepas agar `SCPreferencesCreateWithAuthorization` dapat berjalan dengan Hardened Runtime serta Data Protection Keychain tetap aktif (lihat [ADR 0009](docs/adr/0009-proxy-switcher-authorization.md)). Kriteria selesai mencakup verifikasi baca ulang sistem dan System Settings sesudah ON/OFF, penolakan otorisasi, kegagalan parsial, perubahan manual, rollback bersyarat, serta regresi clipboard. Lihat [catatan implementasi](docs/PROXY_SWITCHER_IMPLEMENTATION.md).

### 2.3 Prioritas

P0 = wajib untuk V1; P1 = setelah V1 stabil; P2 = eksplorasi, tidak diimplementasikan tanpa persetujuan.

| Modul | P0 (V1) | P1 | P2 |
|---|---|---|---|
| Menu bar | Panel, background, quit, login item | Panel alternatif bila dibutuhkan | — |
| Clipboard | Text, URL, gambar, HTML/RTF, multi-item terbatas, dedup | Format tambahan tervalidasi | File/dokumen lengkap |
| Koleksi | Folder satu tingkat, favorit, pin riwayat sebagai saved item, editor teks | Tag, nested folder, drag reorder | Shared collections |
| Search | Isi teks, judul, folder, jenis, sumber opsional | Pencarian lanjutan, OCR lokal opt-in | Semantic search |
| Template | Teks statis | Variabel, preview, validasi | Snippet expansion global |
| Keamanan | Enkripsi, izin, pause, pengecualian, purge | Touch ID untuk UI, backup terenkripsi | Integrasi MDM yang disetujui |
| Keyboard | Hotkey global bila API resmi terbukti, navigasi panel, paste langsung opsional setelah opt-in | Quick slots configurable | — |
| Distribusi | .app lokal | .dmg signed/notarized | Mac App Store / deployment perusahaan |

### 2.4 Non-goals

Tidak ada backend, Supabase, Firebase, Google Sheets, akun online, sinkronisasi iCloud, AI pada data clipboard, telemetry, iklan, keylogger, screen recorder, akses jaringan atau sistem monitoring karyawan. Tidak ada pencatatan ketikan. Tidak memonitor perangkat orang lain, tidak menyembunyikan proses dari pengguna, tidak melewati Gatekeeper, TCC, MDM, kebijakan IT atau pembatasan aplikasi sumber. Tidak menyimpan file copy/cut dari Finder sebagai isi file pada V1. Tidak menjanjikan fidelity semua format proprietary Excel atau aplikasi lain.

## 3. Lingkungan pengembangan

### 3.1 Informasi yang diberikan pemilik

```text
Device: MacBook Air M2
swift-driver version: 1.168.6
Apple Swift version 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1)
Target: arm64-apple-macosx27.0.0
```

Output ini adalah informasi toolchain yang dilaporkan pemilik, bukan hasil pemeriksaan langsung. Target compiler default tidak membuktikan versi OS yang terpasang, versi SDK Xcode aktif, atau minimum deployment target aplikasi.

### 3.2 Preflight wajib oleh Codex

Jalankan dari folder project yang dipilih pemilik, jangan menggunakan `sudo` atau mengganti Xcode aktif tanpa persetujuan:

```bash
pwd
uname -m
sw_vers
swift --version
xcode-select -p
xcodebuild -version
xcrun --find swift
xcrun swift --version
xcrun --sdk macosx --show-sdk-version
xcodebuild -showsdks
git --version
df -h .
```

Catat hasil di `docs/ENVIRONMENT.md`. Jika hanya Command Line Tools yang tersedia, pemilik perlu memasang Xcode penuh yang kompatibel. Buka Xcode dan selesaikan setup/license melalui UI. Jangan menebak path Xcode atau otomatis memperbarui OS/toolchain.

### 3.3 Konfigurasi Xcode

| Setting | Nilai |
|---|---|
| Product | ClipDesk |
| Template | macOS App |
| Interface / Language | SwiftUI / Swift |
| Swift language mode | Swift 6 (`SWIFT_VERSION = 6.0`), bukan angka versi compiler 6.4.2 |
| Deployment target | `MACOSX_DEPLOYMENT_TARGET = 14.0` jika didukung |
| SDK | macOS SDK dari Xcode aktif; gunakan availability guards |
| Bundle ID | Placeholder `com.example.clipdesk`; pilih ID unik dan stabil sebelum signing |
| Architecture | arm64 development; arm64 + x86_64 untuk universal release jika dibutuhkan |
| Info | `LSUIElement = YES` / Application is agent (UIElement) |
| Capability | App Sandbox aktif; tidak ada network entitlement |
| Tests | Unit test + integration test + UI/smoke tests |
| Signing | Local development menggunakan metode yang didukung Xcode; Team dipilih pemilik |

`LSUIElement` menyembunyikan Dock icon normal, bukan menyembunyikan proses. Aplikasi harus tetap terlihat melalui menu bar/Activity Monitor dan dapat dihentikan. Jangan menjadikan aplikasi daemon atau root service. Pastikan App Sandbox dan Keychain benar-benar berfungsi dengan identitas signing yang dipilih.

### 3.4 Setup manual jika folder kosong

1. Buat folder kerja `ClipDesk` pada lokasi pilihan pemilik. Letakkan `PRD.md` di root.
2. Di Xcode pilih File → New → Project → macOS → App; isi nama ClipDesk, SwiftUI, Swift, SwiftData bila opsi tersedia.
3. Simpan project dalam folder kerja (hindari root bersarang tanpa sengaja). Buka folder yang berisi `.xcodeproj` dan PRD di Codex.
4. Bila folder sudah berisi project, Codex harus memeriksa dan memakai project itu, bukan membuat project kedua. Inisialisasi Git lokal hanya bila belum ada repo dan sesuai izin pemilik.
5. Validasi `xcodebuild -list` dan build baseline sebelum mengubah fitur. Jangan memasukkan data clipboard nyata ke Git.

## 4. Technology stack

| Komponen | Teknologi | Alasan / aturan |
|---|---|---|
| UI | SwiftUI | View declarative, reusable, aksesibilitas native |
| Menu bar / panel | AppKit `NSStatusItem` + `NSPopover` hosting SwiftUI | Kontrol presentasi programatik untuk hotkey; spike bandingkan `MenuBarExtra` |
| Clipboard | AppKit `NSPasteboard` / `NSPasteboardItem` | API sistem resmi, tidak membaca keystroke |
| Lifecycle | NSApplication/App delegate bridge | Service tetap hidup saat panel tertutup |
| Persistence | SwiftData + Foundation FileManager | Database metadata dan blob terpisah |
| Encryption | CryptoKit AES.GCM, HMAC-SHA256, Security/Keychain | Payload lokal terlindungi dan fingerprint tidak berupa hash polos |
| Image | ImageIO, CoreGraphics, NSImage untuk UI | Thumbnail downsample tanpa decode penuh saat list |
| Concurrency | Swift 6 actors, structured concurrency | Isolasi state, I/O nonblocking |
| Login item | ServiceManagement `SMAppService.mainApp` | Registrasi atas permintaan pengguna |
| Shortcut | API sistem resmi yang lolos spike sandbox | Tidak menggunakan event tap global atau meminta Input Monitoring |
| Settings | UserDefaults/AppStorage untuk preferensi non-sensitif | Data penting tidak masuk preferences |
| Logging | OSLog / signposts | Metadata operasional saja, tanpa isi clipboard |
| Testing | XCTest / Swift Testing sesuai toolchain | Fake pasteboard, clock, key store, integration fixtures |
| Build | Xcode / xcodebuild | Native toolchain; tanpa npm, Electron, Python runtime |

**Strategi menu bar:** `MenuBarExtra(.window)` sesuai untuk panel sederhana, tetapi pembukaan programatik via global hotkey perlu divalidasi. Untuk kebutuhan ini, baseline V1 adalah satu `NSStatusItem` + `NSPopover` berisi `NSHostingController`. Jika spike membuktikan MenuBarExtra memenuhi seluruh kebutuhan, boleh dipilih dengan ADR. Jangan memakai keduanya secara bersamaan. Jangan mengakses private API, introspeksi private view hierarchy atau library menu bar tanpa persetujuan.

**Strategi dependency:** 0 package eksternal untuk P0. Jika hotkey tidak dapat diimplementasikan stabil dengan API resmi, rilis awal bisa tetap click-to-open dengan status P0 hotkey belum terpenuhi; dokumentasikan blocker dan minta keputusan sebelum menyatakan V1 selesai. Jangan mengakali keterbatasan akses sistem.

## 5. Pengguna dan alur kerja

### 5.1 Persona

| Persona | Kebutuhan utama |
|---|---|
| Staf operasional | Template pesan, kode toko, link dashboard, screenshot laporan |
| Admin / data analyst | Salinan angka, TSV, potongan tabel, link dan catatan |
| Supervisor | Template email, informasi referensi, pencarian cepat |

Contoh pada dokumen dan fixture harus fiktif. Tidak menggunakan data internal atau data pelanggan asli untuk development.

### 5.2 Alur penggunaan utama

```mermaid
flowchart TD
    A[Pengguna menyalin data di aplikasi lain] --> B{Capture aktif dan diizinkan?}
    B -- Tidak --> C[Tidak disimpan]
    B -- Ya --> D{Lolos filter privasi dan batas ukuran?}
    D -- Tidak --> C
    D -- Ya --> E[Normalisasi representasi dan enkripsi]
    E --> F[Simpan atau perbarui riwayat duplikat]
    F --> G[Klik ikon menu bar atau hotkey]
    G --> H[Cari dan pilih item]
    H --> I[Salin ke clipboard]
    I --> J[Panel tutup lalu paste manual atau melalui opsi paste langsung]
    H --> K[Simpan ke koleksi permanen]
```

### 5.3 Onboarding

Pertama kali membuka aplikasi: tampilkan panel onboarding yang ringkas, jelaskan clipboard bisa berisi data sensitif, semuanya diproses lokal, batas retensi, tombol pause dan keterbatasan filter. Sediakan aksi **Aktifkan riwayat** dan **Gunakan koleksi saja**. Capture default OFF sampai opt-in eksplisit. Tidak ada login, tidak ada tutorial panjang, tidak membaca isi clipboard yang sudah ada sebelum persetujuan. Launch at login merupakan pilihan terpisah, default OFF.

### 5.4 Penggunaan sehari-hari

- Buka ClipDesk melalui klik ikon atau hotkey.
- Cari berdasarkan kata kunci, jenis atau folder; pilih hasil dengan mouse/keyboard.
- Klik item atau tekan Enter. Default menyalin ke clipboard. Jika opsi paste langsung aktif dan izin pengiriman event diberikan, ClipDesk menutup panel dan mengirim Command+V ke aplikasi asal yang masih fokus. Tombol Salin selalu melakukan copy saja. Jika tujuan berubah atau akses ditolak, pengguna dapat mencoba paste manual.
- Untuk informasi jangka panjang, gunakan Simpan ke Koleksi atau buat catatan baru secara manual.
- Pause saat akan menyalin data yang tidak boleh tersimpan. Resume tidak mengimpor clipboard yang disalin ketika pause.

## 6. Spesifikasi fungsional

### FR-01 — Menu bar dan lifecycle (P0)

- Ikon monochrome SF Symbol `clipboard` atau simbol yang diverifikasi tersedia pada target minimum; status pause/blocked menggunakan simbol yang jelas dan tooltip.
- Klik kiri toggle panel. Menu tindakan menyediakan Settings, Pause/Resume, About, Quit. Semua fungsi juga tersedia lewat keyboard di panel; tidak tergantung klik kanan.
- Saat aplikasi diluncurkan setelah onboarding: tidak tampil jendela utama, tidak tampil Dock icon, tidak mengambil fokus secara otomatis.
- Panel terikat pada status item, menyesuaikan visible frame layar, bekerja pada multi-monitor, mode fullscreen dan menu bar dengan notch sejauh OS menyediakan ruang.
- Escape/click outside menutup panel; editor yang belum tersimpan meminta konfirmasi sebelum kehilangan perubahan. Menutup panel bukan quit.
- Quit menghentikan monitor, hotkey, observasi dan task dengan benar, flush perubahan yang sudah diterima, tanpa meninggalkan helper.
- Satu monitor dan satu status item per proses; hindari beberapa instance UI yang menulis ke store bersamaan.

### FR-02 — Clipboard history otomatis (P0)

- Deteksi perubahan `NSPasteboard.general.changeCount`, hanya baca isi saat ada perubahan dan capture aktif.
- Simpan item baru berdasarkan waktu teramati. Tampilkan terbaru di atas, dengan jenis, preview, waktu relatif, dan sumber opsional.
- Tidak memonitor keyboard. Menangkap data yang ditulis programatis ke general pasteboard juga mungkin; jelaskan bahwa ini bukan hanya Command+C.
- Duplikat berdasarkan fingerprint yang sesuai jenis/representasi; perbarui `lastCapturedAt` dan `captureCount` tanpa membuat entri identik baru.
- Salinan yang ditulis ClipDesk sendiri tidak ditambahkan lagi ke riwayat; cegah feedback loop tanpa mengabaikan copy eksternal berikutnya.
- Riwayat tidak diedit in-place. Aksi Edit menghasilkan saved item baru. Tampilkan jumlah item, empty state, pause/blocked state.
- Hapus satu item, pilih beberapa item (mode pemilihan), hapus riwayat keseluruhan setelah konfirmasi. Jangan hapus koleksi ikut serta.
- Copy kembali menulis representasi yang didukung ke clipboard, tidak membuka URL atau menjalankan kode.

#### Format yang didukung

| Format | Capture / restore | Batas / catatan |
|---|---|---|
| Plain text / angka / emoji | Preserve Unicode dan newline asli | Jangan trim atau normalisasi untuk restore |
| URL | Text + URL representation yang valid | Jangan fetch metadata atau membuka otomatis |
| Rich text | RTF dan plain fallback | Preview plain; paste tergantung target app |
| HTML | HTML + text fallback jika tersedia | Jangan render HTML aktif / remote resource |
| TSV / potongan tabel | Simpan tab dan newline; HTML bila tersedia | Uji Excel, Numbers, Sheets; format proprietary tidak dijamin |
| PNG / TIFF / gambar lain yang bisa dikonversi | Simpan representasi gambar yang diizinkan; thumbnail | Prioritaskan fidelity; konversi hanya jika perlu, tanpa resize original diam-diam |
| Multi-item pasteboard | Simpan sebagai satu transaksi terurut bila seluruh item lolos filter dan jenis didukung | Batas 10 item; jika campuran tidak didukung, skip transaksi secara aman |
| File URL / Finder copy / file promises | Tidak didukung V1 | Jangan baca file dari path yang tersalin, jangan resolve file promise |
| PDF, dokumen lengkap, format proprietary | Tidak didukung | Jangan persist tipe arbitrer atau opaque blob tanpa allowlist |

Jika transaksi memiliki representasi yang tidak dikenal, abaikan representasi tersebut hanya bila seluruh item masih bisa direkonstruksi dari representasi yang didukung dan tidak ada indikator file/rahasia; selain itu skip transaksi. Tampilkan keterbatasan format dengan jujur. Screenshot hanya masuk apabila ditulis ke clipboard; screenshot yang disimpan sebagai file tidak dipantau.

### FR-03 — Pencarian dan filter (P0)

- Search focus otomatis saat panel history dibuka kecuali ada editor aktif.
- Pencarian case-insensitive, mendukung Unicode, sebagian kata, kata ganda (AND), nama koleksi, judul, tipe, sumber opsional.
- Query menggunakan normalisasi khusus pencarian; tidak mengubah payload asli. Debounce 120–200 ms, batalkan task lama saat query berubah.
- Filter Semua, Teks, Gambar, Link, Tabel; kategori tabel adalah heuristik TSV/HTML, bukan jaminan format Excel.
- Sort history by lastCapturedAt desc + ID tie-breaker; koleksi by updatedAt desc, opsi nama.
- Search history dan saved items sesuai scope tab; daftar hasil incremental. Preview gambar tidak di-OCR pada V1.
- Tidak menyimpan riwayat query atau plaintext index ke disk. Search decrypted text dilakukan lokal, terbatas, hanya saat panel terbuka; lihat bagian 8 dan 12.

### FR-04 — Koleksi permanen (P0)

- Buat, rename, hapus folder satu tingkat; folder bawaan `Umum` tidak dapat dihapus dan menjadi fallback.
- Simpan item dari history dengan judul, folder, catatan opsional dan favorit. Saved item memiliki identitas independen; auto-delete history tidak menghapus saved item.
- Buat teks atau link manual, edit judul/isi/catatan, pindah folder, duplikasi, hapus dengan konfirmasi. Gambar masuk dari history atau clipboard atas aksi pengguna, tanpa file import V1.
- Saved image preview read-only; replacement gambar jika dibutuhkan P1. Semua tipe dapat di-copy kembali.
- Judul wajib 1–120 karakter setelah trim; folder 1–60; nama folder unik case-insensitive; isi teks harus memiliki konten (boleh memuat spasi/newline bermakna).
- Menghapus folder menawarkan pindahkan item ke Umum (default) atau hapus folder beserta item dengan konfirmasi eksplisit jumlah item.
- Favorit adalah flag di saved item; pin history = simpan ke koleksi dan tandai favorit, bukan pengecualian retensi history.
- Jika kuota koleksi tercapai, tolak penyimpanan baru tanpa menghapus data permanen lama; arahkan ke Storage settings.
- Drag/drop untuk reorder dan pindah folder, tag dan subfolder masuk P1; P0 memiliki aksi menu yang setara.

### FR-05 — Template (P0 statis, P1 variabel)

Template statis merupakan saved text dengan tipe template dan bisa langsung disalin. P1 memperkenalkan placeholder sederhana:

```text
Selamat siang Bapak/Ibu,
Mohon dibantu pengecekan pesanan berikut:
Kode Toko: {{kode_toko}}
Shipment: {{shipment}}
Keterlambatan: {{durasi}}
Mohon diinformasikan kendalanya. Terima kasih.
```

P1: parser deterministik, nama variabel `[A-Za-z_][A-Za-z0-9_]{0,39}`, maksimal 20 variabel unik, urutan sesuai kemunculan pertama; pengulangan placeholder memakai nilai sama. Form dinamis, preview live, copy hasil jika field wajib lengkap. Jangan evaluasi expression, script, HTML, URL atau AI. Simpan nilai input hanya di RAM; hasil tidak otomatis masuk history. Template asli tidak berubah saat dipakai. Placeholder rusak ditandai sebelum simpan/copy. Escape literal brace didefinisikan dan diuji sebelum fitur rilis.

### FR-06 — Shortcut keyboard (P0/P1)

| Shortcut awal | Aksi | Scope |
|---|---|---|
| Cmd+Shift+V | Toggle panel | Global, jika berhasil terdaftar |
| Cmd+F | Fokus search | Panel |
| Arrow Up/Down | Pindah pilihan | Panel, tidak mengambil alih editor |
| Enter | Copy item terpilih | Panel list |
| Esc | Tutup panel / batal dialog | Panel |
| Cmd+Shift+S | Simpan item terpilih ke koleksi | Panel, global save opsional P1 |
| Cmd+1–9 | Quick slots favorit | Panel, P1 |

Global hotkey dapat diubah dan dinonaktifkan; validasi modifier, deteksi konflik saat registrasi, tidak override sistem. Gunakan spike API publik (contoh `RegisterEventHotKey` dari HIToolbox jika tersedia dan kompatibel sandbox; verifikasi SDK dan status deprecation). Jangan menggunakan global keyboard monitor, CGEvent tap, atau Input Monitoring. Opsi paste langsung hanya boleh meminta izin pengiriman event di Aksesibilitas macOS atas aksi eksplisit pengguna. Fallback click-to-open selalu tersedia. Unregister hotkey lama saat mengganti pengaturan; rollback jika registrasi baru gagal.

### FR-07 — Pengaturan (P0)

Tab General, Privacy, Storage, Shortcuts, About. Pengaturan tetap setelah relaunch. Capture opt-in, Pause 15 menit/1 jam/sampai diaktifkan kembali, start at login, simpan gambar, retensi, limit history, daftar aplikasi dikecualikan, filter rahasia, clear history, clear all data, shortcut, bahasa/appearance. Tampilkan status izin akses clipboard dan login item sesuai API/hasil aktual, bukan sekadar toggle UI. Tidak ada menu cloud sync palsu.

### FR-08 — Launch at login (P0)

Gunakan `SMAppService.mainApp.register()` / `unregister()` jika didukung. Tampilkan status sebenarnya termasuk requires approval; arahkan pengguna ke pengaturan macOS bila perlu. Tidak menambah LaunchAgent/Daemon manual. Login item tidak otomatis mengubah persetujuan capture. Uji registrasi, unregistrasi dan relogin pada .app yang terpasang di lokasi normal.

### FR-09 — Preview dan copy (P0)

Preview text maksimal beberapa baris di list, full view saat dipilih; gambar dengan thumbnail proporsional dan preview lebih besar on demand. Tombol Copy memberi feedback singkat hanya setelah operasi tulis berhasil. Jika gagal, tampilkan error dan pertahankan panel. Jangan menghapus clipboard yang lama hanya untuk membuka panel. Bila proses restore sebagian gagal, laporkan bahwa clipboard mungkin berubah; tidak ada jaminan transaksi atomik lintas aplikasi. Jangan membuka link otomatis, jangan menyisipkan teks ke aplikasi lain tanpa aksi pengguna.

### FR-10 — Backup dan lock (P1)

Export/import backup encrypted archive saja; desain format, autentikasi, passphrase KDF yang tervalidasi, recovery dan bounded parsing melalui ADR terpisah. Jangan ekspor plaintext massal atau backup diam-diam pada V1. Touch ID via LocalAuthentication opsional; hanya melindungi akses UI kecuali arsitektur kunci dirancang ulang; tidak mengklaim melindungi data dari malware atau OS account yang sudah terkompromi. Lock/pause saat screen lock dan suspend monitoring ketika sesi tidak aktif wajib P0 bila event publik tersedia; lihat keamanan.

## 7. UIUX dan design system

### 7.1 Arah visual

Native macOS utility, tenang, ringkas, bukan dashboard web. Inspirasi: efisiensi keyboard Maccy/Raycast dan organisasi visual Paste. Tidak meniru aset, merek, atau tampilan proprietary secara identik. Gunakan SF Symbols, system font, system appearance, semantic colors, material native. Liquid Glass hanya pada toolbar atau permukaan yang relevan dengan availability guard; gunakan material native biasa pada OS lama, Reduce Transparency dan kondisi performa rendah. Jangan memberi blur pada setiap row.

### 7.2 Layout panel

Ukuran awal 400 × 540 pt, adaptif terhadap visible frame (sekitar 340–480 pt lebar; tinggi 360–640 pt bila ruang cukup). Hindari hardcode posisi layar. Editor dan Settings dapat menggunakan window native terpisah yang dibuka eksplisit. Panel tidak harus resizable pada V1.

```text
┌────────────────────────────────────────────┐
│  Clipboard  ClipDesk          Pause   ⚙    │
│  [ Cari teks, gambar, atau data... ]       │
│  Riwayat       Favorit       Koleksi       │
│  Semua  Teks  Gambar  Link  Tabel           │
│ ────────────────────────────────────────── │
│  Hari ini                         12 item  │
│  ▸ Teks follow-up toko ...       12:39     │
│      WhatsApp (perkiraan)       [☆] [Copy]  │
│    [Thumbnail] Screenshot        12:37     │
│                                  [☆] [Copy]│
│    T001   Toko A   120           12:35     │
│    dashboard.example.com         12:30     │
│                                            │
│  ● Riwayat aktif           ↑↓  ↵ Copy      │
└────────────────────────────────────────────┘
```

Header dan footer stabil, content scrollable. List row compact 52–72 pt untuk teks, 72–100 pt untuk gambar jika perlu. Panel koleksi: list folder + isi folder dalam satu tingkat navigasi; breadcrumb singkat dengan back. Favorit menampilkan saved item bertanda bintang. Context menu menyediakan Copy, Simpan, Edit (saved), Pindah, Hapus sesuai tipe. Jangan menampilkan tindakan yang tidak tersedia.

### 7.3 Screen inventory

| ID | Screen | Konten / aksi utama |
|---|---|---|
| UI-01 | Onboarding | Privasi, retensi, aktifkan capture / koleksi saja |
| UI-02 | History | Search, filter, list, select, copy, save, delete |
| UI-03 | Favorites | List saved items, copy, unstar |
| UI-04 | Collections | Folder, add item, rename, move, delete |
| UI-05 | Editor | Title, folder, type, text, notes, favorite, save/cancel |
| UI-06 | Detail | Preview aman, copy, metadata ringkas, tindakan konteks |
| UI-07 | Settings | General, Privacy, Storage, Shortcuts, About |
| UI-08 | Confirm/Error | Destructive action, permission denied, disk full, key error |
| UI-09 | Template P1 | Input variabel, preview, copy, cancel |

### 7.4 Design tokens

| Token | Aturan awal |
|---|---|
| Space | 4, 8, 12, 16, 24 pt |
| Radius | Ikuti native controls; custom cards 8–12 pt |
| Font | `.body`, `.caption`, `.headline`; tidak memasang font eksternal |
| Color | Primary/secondary/system accent, system red untuk tindakan destruktif |
| Icon | SF Symbols 14–18 pt, label aksesibilitas untuk icon-only |
| Motion | Native transition singkat; hormati Reduce Motion |
| Focus | Indikator selected row/focus terlihat di dark/light |

Tidak memakai warna sebagai satu-satunya indikator status. VoiceOver labels, keyboard-only workflow, contrast, Reduce Motion/Transparency harus diuji. Gunakan String Catalog bila tersedia, format tanggal/angka mengikuti locale. Jangan menampilkan toast berisi isi clipboard. Preview rahasia dapat disembunyikan secara manual saat screen sharing; aplikasi tidak mengklaim mendeteksi semua screen recording.

### 7.5 State matrix

- Loading: shell cepat tampil, data incremental; tidak spinner tanpa batas.
- Empty: jelaskan cara menyalin atau membuat item, sesuai tab.
- No results: tampilkan reset filter.
- Paused: status jelas, tombol Resume; koleksi tetap berfungsi.
- Permission blocked: tidak polling isi berulang; petunjuk pengaturan sistem, retry atas tindakan pengguna.
- Error store/key: capture dihentikan; data tidak dihapus otomatis.
- Quota reached: ringkasan kapasitas, tindakan Storage settings.
- Editor dirty: Save, Discard, Cancel sebelum menutup atau berpindah.

## 8. Arsitektur teknis

### 8.1 Aliran data

```mermaid
flowchart LR
    PB[NSPasteboard] --> MON[ClipboardMonitor]
    MON --> POL[PrivacyPolicy + Limits]
    POL --> PIPE[CapturePipeline]
    PIPE --> CR[CryptoService]
    CR --> REPO[LocalRepository]
    REPO --> DB[(SwiftData)]
    REPO --> FS[(Encrypted blobs)]
    REPO --> SEARCH[Ephemeral SearchService]
    SEARCH --> VM[Panel state]
    VM --> UI[SwiftUI views]
    UI --> COPY[ClipboardWriter]
    COPY --> PB
    KEY[Keychain] --> CR
```

Tidak ada panah ke internet. General pasteboard milik OS dapat berpartisipasi dalam Universal Clipboard jika fitur sistem aktif; aplikasi tidak dapat menjamin clipboard hanya berada pada perangkat ini setelah copy. Kebijakan perusahaan dan pengaturan Handoff tetap berlaku.

### 8.2 Struktur repository

```text
ClipDesk/
├── PRD.md
├── AGENTS.md                     # dibuat Codex dari bagian 17, ringkas
├── README.md
├── .gitignore
├── ClipDesk.xcodeproj/
├── ClipDesk/
│   ├── App/
│   │   ├── ClipDeskApp.swift
│   │   ├── AppDelegate.swift
│   │   └── AppCoordinator.swift
│   ├── Core/
│   │   ├── Clipboard/
│   │   │   ├── PasteboardClient.swift
│   │   │   ├── ClipboardMonitor.swift
│   │   │   ├── CapturePipeline.swift
│   │   │   ├── ClipboardWriter.swift
│   │   │   └── ClipboardRepresentation.swift
│   │   ├── Persistence/
│   │   │   ├── StoreFactory.swift
│   │   │   ├── LocalRepository.swift
│   │   │   └── SchemaMigration.swift
│   │   ├── Storage/
│   │   │   ├── BlobStore.swift
│   │   │   ├── RetentionService.swift
│   │   │   └── ThumbnailService.swift
│   │   ├── Security/
│   │   │   ├── CryptoService.swift
│   │   │   ├── KeyStore.swift
│   │   │   └── PrivacyPolicy.swift
│   │   ├── Search/
│   │   ├── Hotkeys/
│   │   └── System/               # LoginItem, lifecycle, logging
│   ├── Models/
│   ├── Features/
│   │   ├── MenuBar/
│   │   ├── Onboarding/
│   │   ├── History/
│   │   ├── Collections/
│   │   ├── Editor/
│   │   ├── Templates/
│   │   └── Settings/
│   ├── DesignSystem/
│   └── Resources/
├── ClipDeskTests/
├── ClipDeskUITests/
├── docs/
│   ├── ENVIRONMENT.md
│   ├── PROGRESS.md
│   ├── TEST_REPORT.md
│   └── adr/
└── scripts/                       # hanya bila diperlukan, shell native
```

Struktur logis, bukan perintah membuat semua file kosong. Buat file saat fitur dibutuhkan. Satu app target utama dan test targets; tidak membuat banyak Swift Packages sebelum kebutuhan nyata.

### 8.3 Kontrak komponen

| Komponen | Kontrak / tanggung jawab |
|---|---|
| PasteboardClient | Read metadata/representasi allowlisted, snapshot change token; tulis transaction; fake untuk tests |
| ClipboardMonitor | Start/stop/pause/resume; lifecycle; tidak bergantung pada panel view |
| PrivacyPolicy | Keputusan allow/skip dengan reason enum; memeriksa metadata sebelum payload |
| CapturePipeline | Bounded validation, classify, encrypt, dedup, repository commit |
| LocalRepository | Query DTO, CRUD, transaksi dan reference integrity; satu jalur writer |
| BlobStore | Encrypted staging, atomic rename, safe UUID path, read/delete, recovery |
| CryptoService | Envelope, AES-GCM, HMAC, versioning, tidak mengenal UI |
| KeyStore | Load/create key dengan status eksplisit, tidak membuat key baru saat store lama ada |
| SearchService | Incremental search, cancellation, no disk plaintext index |
| ThumbnailService | ImageIO downsample, encrypted thumbnail, bounded cache |
| RetentionService | History TTL/count/size, orphan sweep, tidak menghapus saved refs |
| HotkeyService | Register/unregister, conflict reporting; membuka panel saja |
| LoginItemService | Status dan registrasi SMAppService |
| AppCoordinator | Startup/recovery, session lifecycle, state machine, menu bar |

### 8.4 Concurrency dan error model

- `@MainActor` untuk UI dan operasi AppKit yang memerlukan main thread. Verifikasi kontrak thread SDK; snapshot pasteboard dibuat sebagai value DTO immutable sebelum diteruskan.
- Satu actor/repository owner untuk operasi SwiftData; gunakan `@ModelActor` jika tepat. Model dan ModelContext tidak dikirim lintas actor; UI memakai value DTO/ID.
- CPU berat (enkripsi besar, image decode, indexing) diproses worker terisolasi; jangan memblok main actor. Task cancellation pada search/preview/panel close.
- Queue capture serial dengan batas maksimal 2 snapshot pending, backpressure eksplisit; jika overload, skip secara aman dan catat counter agregat, bukan isi. Jangan membuat Task tidak terbatas per polling tick.
- `Sendable` hanya untuk tipe yang benar-benar aman. Tidak menggunakan `@unchecked Sendable`, `nonisolated(unsafe)` atau mematikan strict concurrency untuk menghilangkan error tanpa ADR dan bukti.
- Typed errors: `permissionDenied`, `unsupportedType`, `sizeLimit`, `changedDuringRead`, `keyUnavailable`, `storeUnavailable`, `diskFull`, `corruptPayload`, `hotkeyConflict`, `writeFailed`, `cancelled`. UI mapping ke pesan singkat, log tanpa payload.
- Dependency injection melalui initializer; protocol hanya pada boundary yang perlu fake. Hindari singleton global selain satu coordinator yang diatur lifecycle-nya.

### 8.5 Search dan cache

Karena payload dienkripsi, jangan menjadikan judul atau isi plaintext di SQLite untuk kemudahan search. Ambil metadata terbatas per page, decrypt text/judul yang dibutuhkan. Search pada history bounded 2.000 dan saved items bounded 2.000; lakukan scanning batch di background dan tampilkan hasil bertahap. Jangan decrypt gambar untuk search teks. Gunakan ephemeral in-memory search cache maksimal 12 MiB; hapus saat panel tutup/lock/quit. Jika target performa belum tercapai, ukur dan buat ADR sebelum memperkenalkan indeks persistent atau mengubah skema privasi. Row list memuat thumbnail on demand, bukan full image.

## 9. Model data dan storage

### 9.1 Desain skema awal

SwiftData dengan `VersionedSchema` sejak V1, local configuration tanpa CloudKit (gunakan API konfigurasi `.none` yang didukung). ID UUID; timestamp `Date` UTC secara internal, format lokal di UI. Enum disimpan dengan raw value yang tervalidasi. DB metadata non-sensitif minimum; ciphertext di DB hanya untuk metadata pribadi kecil. Payload besar di blob store.

| Entity | Field utama | Aturan |
|---|---|---|
| `HistoryItem` | id, payloadID, kind, firstCapturedAt, lastCapturedAt, captureCount, encryptedSource, byteCount | Tidak diedit; TTL berdasarkan lastCapturedAt; satu fingerprint aktif |
| `SavedItem` | id, payloadID, collectionID, kind, encryptedTitle, encryptedNote, isFavorite, createdAt, updatedAt | Tidak terkena TTL; edit menghasilkan payload baru/copy-on-write |
| `Collection` | id, encryptedName, createdAt, updatedAt, sortOrder, isDefault | Satu folder default; uniqueness nama dilakukan lokal |
| `PayloadRecord` | id, fingerprintHMAC, envelopeVersion, keyVersion, storageRelativePath, thumbnailRelativePath?, storedBytes, createdAt | Immutable; boleh direferensikan beberapa item; tidak simpan plaintext |
| `AppPreferences` | capture consent, pause, retention, limits, save images, hotkey, appearance, schema version | UserDefaults untuk non-sensitif saja; excluded apps disimpan lokal dengan kebijakan metadata |
| `Template` (P1) | saved item subtype, parserVersion, encrypted definition | Nilai variabel runtime tidak disimpan |

`PayloadRecord` memuat encrypted transaction envelope berisi ordered list items, masing-masing berisi allowed UTI dan byte representations; type manifest sensitif disimpan dalam ciphertext bila tidak dibutuhkan metadata list. Blob path hanya UUID yang dibuat aplikasi; tidak memakai nama file dari clipboard. Source bundle ID/name opsional terenkripsi dan hanya dianggap perkiraan; tidak menyimpan window title atau URL browser yang tidak disalin pengguna.

### 9.2 Integritas dan dedup

- Fingerprint HMAC-SHA256 dengan kunci terpisah dari encryption key; gunakan serialization deterministik length-prefixed, urutan item dipertahankan, representasi type disortir deterministik. Jangan menyimpan hash SHA-256 polos atas password/teks pendek.
- Dedup transaksi identik byte-for-byte untuk representasi allowlisted. Perbedaan formatting dapat menghasilkan item berbeda dan itu benar. Jangan mengubah teks asli untuk dedup.
- Cek existing fingerprint dalam serial repository transaction. Reuse blob yang sama jika identik. `HistoryItem` dan `SavedItem` terpisah; hapus blob hanya jika tidak ada referensi dari keduanya.
- Jangan memakai relationship cascade yang dapat menghapus blob yang masih dipakai saved item. Reference count bila digunakan harus tervalidasi dari relasi saat recovery; jangan percaya counter sebagai satu-satunya sumber.
- Simpan file terenkripsi ke temporary staging dalam app container, atomic rename, lalu commit DB. Bila commit gagal, bersihkan file yang belum dirujuk. Delete DB reference terlebih dahulu kemudian hapus blob tak dirujuk. Saat crash, reconciler membersihkan staging/orphan setelah grace period dan menandai missing/corrupt blob.
- Jangan diam-diam reset store jika migration atau decryption gagal. Stop capture, tampilkan recovery options. Gunakan fixture store versi lama untuk migration tests.

### 9.3 Struktur file

```text
<App Container>/Library/Application Support/ClipDesk/
├── Store/ClipDesk.store             # sidecar SQLite dikelola SwiftData
├── Blobs/<uuid>.clipenc
├── Thumbnails/<uuid>.thumbenc
└── Staging/<uuid>.tmpenc
```

Resolve lokasi melalui Foundation, jangan hardcode absolute home path. Sandbox path dan lokasi sesungguhnya dicatat di README tanpa isi data. Tidak menyimpan di Desktop/Documents/iCloud Drive. File permissions per user; tidak ada world-readable data. Exclude data clipboard dari backup otomatis sejauh API dan kebijakan organisasi memungkinkan, lalu verifikasi; jangan menjanjikan backup OS dapat sepenuhnya dikendalikan. Backup pengguna merupakan fitur P1 yang eksplisit. File staging selalu ciphertext; preview tidak menulis plaintext ke disk.

## 10. Mesin clipboard

### 10.1 State machine

```text
notConsented -> active (explicit consent)
active -> paused (user, screen lock, session inactive)
active -> blocked (OS denies access)
active -> unavailable (key/store/disk failure)
paused -> active (explicit resume, or timed pause ends if session unlocked)
blocked/unavailable -> active (authorized retry + successful health check)
any -> stopped (quit)
```

Persist consent dan manual pause state; session lock tidak boleh mengaktifkan kembali manual pause. Timer pause boleh expire saat asleep, tetapi capture hanya berjalan jika session active dan semua syarat terpenuhi. Pada setiap start/resume, set baseline `changeCount` saat itu tanpa menangkap isi lama. Pilihan rekam otomatis untuk sumber tidak dikenal bersifat opt-in dan disimpan lintas peluncuran. Opsi ini memulai riwayat saat ClipDesk berjalan dan melanjutkannya setelah bangun atau unlock jika izin OS, penyimpanan, dan status jeda mengizinkan. Cabut persetujuan atau reset menghapus pilihan tersebut.

### 10.2 Polling dan capture algorithm

Pseudocode (bukan kode Swift siap produksi):

```text
start:
  require consent, active session, available key/store, permission policy
  observedCount = pasteboard.changeCount
  start one cancellable timer (default 500ms, tolerance 50–100ms)

onTick:
  if state != active: return
  current = pasteboard.changeCount
  if current == observedCount: return
  observedCount = current
  if current == lastOwnWriteCount: return
  inspect allowed metadata and source hints (if permission permits)
  if denied / privacy marker / excluded source / file transaction: skip
  read bounded allowed item representations into immutable snapshot
  if pasteboard.changeCount != current: discard inconsistent snapshot
  if snapshot unsupported / empty / exceeds limits: skip
  enqueue bounded worker
  validate format and image bounds; encrypt; HMAC; commit or update duplicate
  update UI using safe DTO; schedule coalesced retention
```

- `changeCount` bukan event log; polling dapat melewatkan copy cepat, perubahan saat sleep atau transient contents. Tidak menjanjikan 100% capture.
- Jangan mencatat clipboard yang sudah ada pada startup atau sesudah pause. Jika token reset karena perubahan OS, perlakukan sebagai baseline baru atau baca ulang hanya sesuai state machine dan tes.
- Cek `accessBehavior` jika tersedia melalui availability guard, hormati izin sistem. Default/unknown behavior bukan bukti pasti akses diberikan. Jika membaca ditolak, hentikan capture otomatis dan tampilkan petunjuk yang benar; tidak spam permission prompt atau mencoba bypass. Manual collection editor tetap dapat dipakai.
- `NSWorkspace` frontmost application/activation event hanya petunjuk sumber; periksa perkiraan sumber sebelum dan setelah read bila relevan, skip jika sumber dikecualikan atau ambiguity kebijakan strict. Jangan mengklaim sumber pasti dari pasteboard API.
- Prioritaskan privacy marker dari semua item sebelum membaca konten. Clipboard item yang transient, concealed atau auto-generated di-skip secara konservatif sesuai konvensi yang diverifikasi. Jangan menyimpan tipe khusus untuk mengakses data tersembunyi.
- Beberapa pasteboard provider memberi data secara lazy. Batas byte setelah materialisasi tidak mencegah semua alokasi di OS/provider; batasi tipe, jumlah item, concurrency, pengukuran stress dan jangan resolve file promises.
- Screen sleep/wake, session change, lock: gunakan notifikasi publik yang tersedia dan diuji. Bila lock detection tidak andal, dokumentasikan keterbatasan dan blok rilis perusahaan sampai mitigasi disetujui. Jangan memakai private distributed notifications atau meminta hak yang tidak diperlukan.

### 10.3 Restore algorithm

Bangun semua `NSPasteboardItem` terlebih dahulu dari decrypted allowed bytes. Validasi payload, cek state/session sesuai aturan. Clear dan write menggunakan API resmi; simpan changeCount yang dihasilkan sesudah write. Jika memakai marker internal yang terverifikasi, jangan menjadikannya satu-satunya suppression, karena marker mungkin disalin aplikasi lain. Gunakan serial koordinasi monitor/writer sehingga copy sendiri tidak dicapture; jangan mengabaikan token eksternal yang berbeda. Jika write gagal, error harus terlihat. Command+V otomatis hanya dikirim untuk opsi paste langsung yang telah diaktifkan pengguna. Setelah panel tutup, periksa ulang izin pengiriman event, PID aplikasi asal di foreground, secure input, dan token clipboard sebelum mengirim. Jika syarat gagal, jangan mengirim event. URL/tabel/RTF dikembalikan dalam format yang tersimpan, bukan menjalankan isinya.

## 11. Keamanan dan privasi

### 11.1 Threat model

| Ancaman | Mitigasi | Batasan |
|---|---|---|
| Password/OTP ikut tersimpan | Opt-in, exclude apps, concealed markers, heuristic, pause | Tidak ada filter sempurna; source sering ambigu |
| File database disalin | AES-GCM payload/title/note/source, key di Keychain | Metadata waktu/ukuran/jenis masih dapat terlihat |
| Aplikasi lain/OS user berbahaya | Sandbox, file permissions, FileVault disarankan | Tidak melindungi sesi yang sudah dikuasai malware/admin |
| Data keluar ke cloud | No networking, no CloudKit, backup policy, no telemetry | Universal Clipboard/backup OS di luar kontrol penuh aplikasi |
| Clipboard berisi payload berbahaya | Allowlist, bounded parsing, no active HTML, image pixel cap | Framework OS juga perlu pembaruan keamanan |
| Data tertinggal setelah purge | Hapus refs, blob, cache, reset key pada full erase | SSD/APFS snapshots/backups dapat menyisakan jejak; bukan forensic secure erase |
| Log / test / AI exposure | Log reason codes, dummy fixtures, no secret/payload | Developer wajib mematuhi kebijakan data perusahaan |

### 11.2 Privacy policy wajib sebelum capture

- Capture OFF sebelum opt-in; state selalu terlihat di menu bar dan panel.
- Default skip known password managers (contoh Apple Passwords/Keychain Access, 1Password, Bitwarden, KeePassXC bila bundle ID terverifikasi); daftar dapat diedit. Jangan menebak bundle identifier, resolve dari aplikasi terpasang dengan API publik dan uji. Sediakan manual exclude by app picker.
- Skip indikator `org.nspasteboard.ConcealedType`, `org.nspasteboard.TransientType`, `org.nspasteboard.AutoGeneratedType` bila terdeteksi (konvensi ekosistem, bukan jaminan Apple maupun semua app). Validasi daftar melalui referensi bagian 19 dan fixture.
- Filter konservatif atas pola private key, bearer/API token yang jelas, dan OTP/password dengan konteks jelas. Jangan menyimpulkan semua angka 6 digit adalah OTP. Heuristik bisa false positive dan false negative; user dapat menyimpan teks biasa manual dengan sadar, tetapi jangan menyediakan override untuk marker protected atau OS denial.
- Untuk aplikasi/sumber yang tidak diketahui, default skip jika tidak dapat menentukan kebijakan yang aman; opsi capture sumber unknown harus eksplisit dan diberi peringatan. Browser/web page exclusion per situs tidak dijanjikan V1 karena sumber clipboard tidak reliable.
- Tidak mengambil data yang tidak disalin (window title, isi browser tab, dokumen, screen, keypress). Tidak menyimpan isi yang di-skip pada log, analytics, debug dump, temporary file atau cache. Alasan skip hanya enum/counter agregat.
- Pause dan clear accessible maksimal dua tindakan; pause saat screen sharing sensitif dilakukan manual.

### 11.3 Encryption design

- Generate random symmetric encryption key 256-bit dan HMAC key 256-bit independen dengan CryptoKit/Security. Keychain per app/user, non-synchronizable, akses sesuai signing dan platform; jangan hardcode key atau simpan di UserDefaults/Git.
- Gunakan AES.GCM authenticated encryption dengan nonce unik yang dihasilkan API untuk tiap encryption; envelope versi eksplisit, AAD mengikat entity ID + purpose + format/key version secara deterministik. Tidak memakai nonce reuse atau crypto buatan sendiri.
- Encrypt semua konten (plain/rich text, URL, image, thumbnail, title, notes, folder name, source). Metadata struktural minimal (UUID, kind, timestamps, size, flag favorit, relationship) masih plaintext. Dokumentasikan ini; bukan full database encryption.
- Plaintext berada di RAM sementara saat capture/search/preview/copy. Lepas references/cache sesegera mungkin; Swift/runtime tidak memberi jaminan secure zeroization semua copy memori. Tidak membuat klaim zero plaintext RAM.
- Pengecualian yang disetujui pemilik pada 6 Desember 2026 khusus untuk drag keluar gambar. Gestur seret eksplisit boleh membuat satu JPG sementara agar penerima mendapat URL file seperti dari Finder. Gunakan direktori privat aplikasi (0700), file 0600, dan nama acak. Bersihkan saat drag dibatalkan, sepuluh menit sesudah drop, atau pada peluncuran berikutnya untuk sisa sesi sebelumnya. Riwayat, koleksi, thumbnail, dan staging database tetap terenkripsi.
- Keychain failure: fail closed, tidak fallback plaintext. Jika database ada tetapi kunci hilang, jangan generate replacement atau menghapus store otomatis. Tampilkan recovery info. Full reset hanya setelah konfirmasi yang menyebut data hilang.
- Key rotation, encrypted backup dan recovery lintas perangkat masuk P1; jangan mengubah identity/key scheme tanpa migrasi dan tes. FileVault dianjurkan tetapi tidak menggantikan kebijakan perusahaan.

### 11.4 Izin dan release gate

- App Sandbox aktif, tanpa network client/server, screen recording, Input Monitoring, Full Disk Access, contacts, camera, microphone. Izin pengiriman event dalam Aksesibilitas macOS hanya untuk opsi paste langsung, default OFF, atas aksi eksplisit pengguna. Izin ini tidak dipakai untuk inspeksi elemen UI atau pemantauan keyboard. File user-selected entitlement hanya bila fitur benar-benar membutuhkannya dan disetujui.
- Jangan mengubah TCC database, `defaults` untuk mematikan proteksi, Gatekeeper, SIP, entitlements OS atau MDM. Gunakan API publik dan UI pengaturan yang sah.
- No remote analytics, crash SDK pihak ketiga, auto-update network, AI API, embedded browser, tracking identifier. Dependency baru wajib security/license review.
- Untuk penggunaan Head Office, persetujuan IT/pemilik data adalah release gate. Sampai disetujui, gunakan data sintetis dan Mac pribadi/lingkungan uji yang diizinkan. Jangan membawa data kerja ke Codex, GitHub, prompt, screenshot, atau tool pengembangan.
- Pengguna dapat clear history tanpa menghapus koleksi, atau clear all dengan konfirmasi terpisah. Full reset berhenti capture, bersihkan cache/DB/blob secara konsisten, hapus key sesuai prosedur recovery, reset consent. Jangan menghapus general clipboard kecuali tindakan eksplisit terpisah; general clipboard mungkin masih menyimpan salinan terakhir.

## 12. Performa dan batas sumber daya

### 12.1 Target (bukan benchmark terukur)

| Metrik | Target awal | Metode |
|---|---|---|
| RAM idle | < 50 MB physical footprint (stretch), investigasi jika > 100 MB | Instruments/Activity Monitor, release build, panel tertutup 5 menit |
| CPU idle | rata-rata < 0,5% (satuan % satu core pada alat yang digunakan) | sample 5 menit, clipboard tidak berubah |
| Open panel warm | p95 < 200 ms untuk shell interaktif | signpost 30 kali, local history fixture |
| Capture teks | p95 < 1 detik dari copy pada interval default, untuk input kecil dan beban normal | timestamp synthetic writer + commit signpost |
| Search | first results p95 < 250 ms setelah debounce, all results < 1 s untuk fixture normal | 2.000 history + 1.000 saved synthetic texts, cold/warm dicatat |
| Storage .app | < 20 MB stretch untuk release arm64 tanpa data pengguna | `du -sh` dan byte count; universal build terpisah |
| Battery | tidak ada wakeup/CPU berlebihan dibanding baseline | Instruments Energy/CPU, idle 30 menit |
| Stability | tidak crash pada 8 jam idle/use test; memory tidak tumbuh tanpa batas | repeated open/close/capture, compare snapshots |

Jika hardware/SDK berbeda, catat kondisi. Jangan menjanjikan target tercapai tanpa test. Target security dan integritas tidak boleh dikorbankan demi angka. Jika stretch target miss, laporkan dan optimasi berdasarkan profiling, bukan menghapus fitur keamanan.

### 12.2 Default limit

MB di pengaturan dijelaskan sebagai MiB (1 MiB = 1.048.576 byte) bila implementasi menggunakan binary units; konsisten pada UI dan tes. Nilai di bawah menggunakan MiB.

| Setting | Default / hard limit awal |
|---|---|
| Poll interval | 500 ms; dev test 250/500/1000 ms; tidak ada busy loop |
| History TTL | 7 hari; pilihan 1, 7, 30, 90 hari |
| History max count | 2.000; pilihan 100, 500, 1.000, 2.000 |
| History quota | 500 MiB; pilihan 100, 250, 500, 1.024 MiB |
| Saved quota | 1.024 MiB, max 2.000 items; tolak baru jika penuh |
| Text/rich combined per item | 1 MiB max (UTF-8/encoded bytes, seluruh representasi tekstual) |
| Image representation | 20 MiB per image, max 40 megapixel, max sisi 12.000 px |
| Whole transaction | 25 MiB seluruh retained representations; maksimal 10 items |
| Thumbnail | 256 px max dimension; bounded encoded size 256 KiB |
| Thumbnail memory cache | 8 MiB budget, eviction LRU/NSCache + pressure handling |
| Search memory cache | 12 MiB max retained budget, clear when closed |
| List page | 40 rows, fetch next saat mendekati akhir |
| Disk safety reserve | target 250 MiB free; stop new captures if insufficient, handle actual I/O failure |
| Retention | startup + setelah commit secara coalesced + periodic ~15 menit saat aktif |

Batas file dan memory adalah batas aplikasi yang ditargetkan, bukan jaminan provider OS tidak mengalokasikan data lebih dahulu. Periksa integer overflow saat menghitung ukuran/pixel. Jangan decompress image tak terbatas; ImageIO inspect dimensions sebelum downsample. Thumbnail optional; jika gagal, tampilkan placeholder aman, jangan gagal menyimpan original yang valid hanya karena thumbnail.

### 12.3 Retention dan accounting

- Hapus history expired berdasarkan `lastCapturedAt`, lalu oldest-first hingga count dan quota terpenuhi. New item yang sendirian melampaui quota ditolak tanpa menghapus item lain terlebih dulu.
- Quota history dan saved dihitung logical per kategori berdasarkan unique referenced payload + thumbnail bytes di kategori tersebut; shared blob dapat terhitung pada kedua kategori tetapi physical disk usage menghitungnya sekali. UI menjelaskan estimasi logis vs disk fisik termasuk DB/staging/cache.
- Saved items tidak pernah auto-delete untuk memenuhi quota history. Jika penyimpanan permanen penuh, tampilkan error; user pilih data yang ingin dihapus.
- Cleanup tidak boleh memutus shared refs, tidak berjalan tiap polling tick. Atomic data operations dan recovery test wajib.
- Jangan menyimpan preview full image dalam setiap row, hindari eager fetch semua model, debounce search, batalkan task ketika panel tertutup, jangan rebuild seluruh panel karena timer.

## 13. Konfigurasi dan error handling

### 13.1 Default settings

```text
captureConsent = false
captureEnabled = false
pauseUntil = none
launchAtLogin = false
saveImages = true                 # efektif hanya jika capture aktif
excludeUnknownSource = true
sensitiveHeuristics = true
retentionDays = 7
historyLimit = 2000
historyQuotaMiB = 500
savedQuotaMiB = 1024
shortcut = Command + Shift + V
appearance = system
language = system (fallback Indonesia)
closeAfterCopy = true
cloudSync = not implemented
autoPaste = false                  # opt-in + izin pengiriman event macOS
```

Settings validator memeriksa range dan nilai enum; config rusak memakai default aman dan memberikan informasi, bukan diam-diam mengaktifkan capture. Perubahan TTL/quota yang menghapus history menampilkan konfirmasi dan ringkasan sebelum diterapkan. Store version terpisah dari app version.

### 13.2 Error handling matrix

| Kondisi | Perilaku yang diharapkan |
|---|---|
| Permission denied | Stop read, badge status blocked, panduan pengaturan resmi, manual retry |
| Clipboard berubah saat dibaca | Buang snapshot, tunggu perubahan stabil; tanpa partial record |
| Data unsupported/oversize | Skip, counter reason; tidak menampilkan payload sensitif |
| Disk penuh | Stop capture, pertahankan item valid, arahkan ke Storage |
| Keychain gagal | Fail closed, tidak plaintext, retry/recovery manual |
| Store migration gagal | Stop, preserve existing data, dokumentasikan recovery; no auto reset |
| Corrupt blob | Mark unavailable, jangan crash, opsi remove/ref recovery |
| Hotkey conflict | Tetap click-to-open, pesan jelas, rollback shortcut sebelumnya |
| Login item requires approval | Tampilkan status aktual dan petunjuk System Settings |
| Copy gagal | Panel tetap terbuka, error dan retry; jangan klaim sukses |
| App quit saat processing | Stop input, selesaikan operasi aman yang sudah commit atau rollback staging |

Logging hanya kategori, durasi, counts dan error code; no raw text, filename clipboard, URL, source private identifiers, encryption key, search query, atau payload dalam assert. Gunakan logger privacy flags, tetapi tidak mengandalkan redaction untuk data yang seharusnya tidak pernah dilog.

## 14. Testing dan acceptance criteria

### 14.1 Strategi pengujian

Unit tests untuk logic murni, integration tests untuk file/SwiftData/CryptoKit/Keychain fake, smoke/UI tests pada macOS nyata. Gunakan temporary directory dan ephemeral store atau isolated test bundle; jangan menggunakan general pasteboard pengguna dalam automated tests tanpa consent. Manual system clipboard test hanya memakai fixture fiktif dan beri peringatan bahwa clipboard aktif akan berubah. Keychain test account unik; tidak menghapus keychain pengguna lain. Jangan melakukan test dengan data perusahaan asli.

| Test ID | Skenario | Acceptance criteria |
|---|---|---|
| T01 | First launch / opt-in | Tidak membaca payload sebelum consent; koleksi manual berfungsi |
| T02 | Menu bar lifecycle | Ikon muncul; tidak Dock/jendela startup setelah onboarding; klik buka/tutup; quit benar |
| T03 | Copy teks Unicode | Teks, whitespace, emoji, newline persis setelah restore |
| T04 | Copy berulang | Satu history entry; captureCount dan timestamp berubah |
| T05 | Self-write | Restore tidak menambah history; copy eksternal berikutnya ditangkap |
| T06 | Gambar clipboard | Original representation/hasil restore valid; thumbnail tidak merusak original |
| T07 | Excel/Numbers/Sheets | TSV/plain serta HTML/RTF yang didukung restore; keterbatasan didokumentasikan |
| T08 | Multi-item/unsupported | Urutan terjaga; file/promise/unsupported transaction aman di-skip |
| T09 | Privacy marker/excluded app | Skip sebelum membaca bytes jika memungkinkan; tidak ada persistence/log payload |
| T10 | Pause/resume | Tidak menyimpan saat pause; tidak replay clipboard lama; timer state benar |
| T11 | Permission denied | Tidak spam prompt; manual editor berjalan; retry resmi |
| T12 | Search/filter | Case-insensitive, Unicode, incremental, cancellation, tidak ada plaintext index |
| T13 | Collection CRUD | Folder, edit, favorite, move, delete; judul dan uniqueness tervalidasi |
| T14 | Saved survival | Clear/expire history tidak menghapus saved item dan shared blob |
| T15 | Quota/TTL | Oldest-first; batas bytes/count; saved full menolak tanpa menghapus data |
| T16 | Encryption at rest | Tidak ada sentinel plaintext dalam DB/WAL/blob/thumb/staging untuk payload fixtures |
| T17 | Tamper/missing key | Decrypt fail closed; tidak reset data/key otomatis; UI error |
| T18 | Crash recovery | Orphan staging/file dibersihkan; committed records tetap valid |
| T19 | Hotkey conflict | Tidak merebut hotkey; click fallback; konfigurasi rollback |
| T20 | Login item | Register/unregister/status aktual; relogin smoke test |
| T21 | Screen sleep/lock | Monitor suspend; manual pause tidak hilang; resume baseline |
| T22 | Dark/light/accessibility | Keyboard-only, VoiceOver, Reduce Motion/Transparency, multi-monitor |
| T23 | Stress | 2.000 history, 1.000 saved; rapid changes/large image; no crash/unbounded queue |
| T24 | No network | Entitlement audit dan observasi runtime; tidak ada koneksi aplikasi sendiri |
| T25 | Clear all | Konfirmasi, key/refs/files/cache reset konsisten; consent kembali OFF |
| T26 | Migration | Store lama fixture terjaga atau failure jelas; tidak ada destructive recovery |
| T27 | Copy error | Tidak menampilkan sukses palsu; UI dapat retry |
| T28 | Release archive | .app launch pada target, permissions benar, arm64; notarization jika distribusi eksternal |
| T29 | Template P1 | Placeholder valid/repeat/invalid/escape; tidak mengeksekusi input |
| T30 | Performance | Profiling sesuai tabel 12.1; laporan kondisi/hasil aktual dan gap |

T16 adalah pengujian regresi terhadap plaintext fixture, bukan bukti kriptografi atau ketiadaan semua jejak. Tambahkan test key separation, AAD mismatch, nonce handling melalui API, malformed envelope, symlink/path traversal, corrupted image dan integer overflow. Ukur P0 pada MacBook Air M2; kompatibilitas macOS 14 harus diuji pada OS tersebut sebelum klaim release support.

### 14.2 Definition of Done untuk setiap phase

- Build sukses dengan scheme yang benar; test terkait dijalankan dan hasil dicatat (bukan sekadar ditulis).
- Acceptance criteria terpenuhi atau blocker spesifik tercatat; jangan menandai DONE jika belum diuji.
- Tidak menambah dependency/permission tanpa persetujuan; tidak ada secrets, data kerja, atau debug payload di Git.
- Code review diff untuk concurrency, crash, data loss, security, dan accessibility sesuai fitur.
- `docs/PROGRESS.md` diperbarui dengan status, file, test command/result, risiko, next step.

## 15. Tahapan implementasi

Kerjakan satu phase/vertical slice per permintaan Codex. Jangan langsung membangun seluruh PRD dalam satu prompt. Setelah setiap phase, pemilik menguji atau menyetujui lanjut. Tidak ada estimasi waktu palsu; ukuran phase disesuaikan hasil build/test.

| Phase | Hasil | Gate |
|---|---|---|
| 0 — Bootstrap & spike | Preflight, Xcode baseline, Git hygiene, AGENTS, ADR menu bar/hotkey/permission/keychain | Build baseline; preflight tercatat; risiko API terbukti/dicatat |
| 1 — Safe foundation | Menu bar, coordinator, onboarding, pause, privacy policy, keychain, encrypted store, test fakes | T01–T02, T09–T11, T16–T17 untuk fixture |
| 2 — Clipboard engine | Text/URL/rich/table capture, dedup, self-write suppression, history, restore | T03–T05, T07–T08, T27 |
| 3 — Image & resource controls | Image allowlist, encrypted thumbnails, quotas, retention, crash recovery | T06, T15, T18, T23 |
| 4 — Workspace | Collections, editor, favorites, static template, search, keyboard panel | T12–T14, T22 |
| 5 — System integration | Configurable global hotkey, login item, session lifecycle, settings, clear all | T19–T21, T25 |
| 6 — Hardening & release | Security review, migration, no-network check, benchmark, .app packaging | Seluruh P0 tests; T24, T26, T28, T30; persetujuan IT sebelum real data |
| 7 — P1 terpisah | Variable templates, tags, drag/drop, Touch ID, encrypted backup, signed .dmg | Scope disetujui; test tambahan; tidak mengganggu V1 |

Phase 1 tidak mengaktifkan capture nyata sebelum crypto/store/privacy gate lolos. Phase 2/3 gunakan synthetic clipboard fixtures dahulu. Hotkey API spike dilakukan sejak Phase 0 agar tidak memaksa rewrite UI kemudian. P1 bukan bagian dari kelulusan P0.

## 16. Build dan distribusi

### 16.1 Build commands

Jalankan setelah project dibuat; verifikasi nama scheme dan target dahulu. Contoh (sesuaikan jika nama project berbeda):

```bash
xcodebuild -list -project ClipDesk.xcodeproj
xcodebuild -showBuildSettings -project ClipDesk.xcodeproj -scheme ClipDesk
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk \
  -configuration Debug -destination 'platform=macOS' build
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk \
  -configuration Debug -destination 'platform=macOS' test
xcodebuild -project ClipDesk.xcodeproj -scheme ClipDesk \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData build
```

Debug/test signing perlu sesuai Team atau local signing yang didukung. Jangan mematikan code signing untuk menyembunyikan error Keychain/Sandbox. Output release dapat ditemukan melalui `TARGET_BUILD_DIR` dan `FULL_PRODUCT_NAME`; jangan mengasumsikan path tanpa memeriksa. `.build/`, DerivedData, xcuserdata, local secrets dan generated logs di `.gitignore`; jangan ignore project config bersama, test fixtures fiktif atau shared schemes.

### 16.2 Local installation

Build dari Xcode, jalankan .app melalui Finder/Xcode, uji permission dan login item. Jika dipindah ke Applications, pastikan bundle ID dan signing identity konsisten agar Keychain/store tidak kehilangan akses. Uninstall instruksi: Quit, unregister login item lewat app/System Settings, hapus .app; data lokal tidak otomatis terhapus dan perlu opsi Clear All Data terlebih dahulu jika diinginkan.

### 16.3 Distribusi kepada orang lain

Pengembangan lokal tidak memerlukan backend atau hosting. Distribusi profesional di luar Mac App Store umumnya memerlukan Apple Developer Program, Developer ID signing, Hardened Runtime, notarization dan stapling. Harga/program bisa berubah; cek situs Apple sebelum distribusi. App Sandbox tetap dipertahankan. Sertifikat/account/password hanya dikelola pemilik melalui mekanisme resmi, tidak ditaruh di PRD/repo. Gunakan `.dmg` signed/notarized jika disetujui; uji Gatekeeper di Mac terpisah dengan build sebenarnya. Jangan memberi instruksi mematikan proteksi Gatekeeper. Perangkat kantor memerlukan persetujuan IT dan metode instalasi yang diperbolehkan.

### 16.4 Release artifacts

- .app release, signed installer bila diperlukan, version/build number, README instalasi, changelog, license, privacy notice, test report, daftar keterbatasan dan supported OS yang benar-benar diuji.
- Verifikasi arsitektur binary, entitlements, signature, notarization jika berlaku; jangan klaim universal atau supported macOS 14 hanya dari build setting. Tidak ada auto-update jaringan V1.

## 17. Instruksi pengembangan Codex

### 17.1 Aturan utama AI agent

1. Baca PRD sesuai bagian tugas dan `AGENTS.md`. Periksa repo sebelum menulis kode; jangan asumsikan file atau API ada.
2. Mulai dari acceptance criteria, pilih implementasi paling sederhana yang memenuhi tujuan. Hindari overengineering, generic framework, dependency, dan fitur yang belum diminta.
3. Untuk API macOS/Swift yang baru atau tidak yakin, cek SDK aktif, availability dan dokumentasi resmi Apple. Jangan mengarang symbol, API, compiler flag, atau output build.
4. Security, data integrity, privacy dan permission rules adalah invariant. Tidak boleh melemahkan test, encryption, sandbox atau signing agar build terlihat hijau.
5. Buat perubahan kecil dan dapat ditinjau. Jangan mengubah project lain, path di luar repo, konfigurasi global, OS permissions, kredensial atau menjalankan perintah destruktif tanpa persetujuan.
6. Jalankan build dan test terkait; laporkan command dan hasil sebenarnya. Jika environment tidak memungkinkan, beri status NOT RUN/BLOCKED, bukan PASS.
7. Jangan menulis ulang file yang tidak terkait, mengganti stack, atau membuat mock UI yang tampak aktif padahal belum terhubung. Gunakan placeholder yang diberi label jelas hanya selama fase development.
8. Jangan menggunakan data perusahaan untuk contoh, screenshot, test, logging, prompt, Git, atau mengirim ke AI. Semua fixture sintetis.
9. Jangan commit/push/publish/install ke perangkat lain tanpa instruksi pemilik. Jangan menghapus perubahan lokal pemilik. Jika git dirty, cek diff dan lindungi perubahan yang sudah ada.
10. Jika ambiguity kecil, pilih default PRD dan dokumentasikan. Jika menyangkut kehilangan data, izin baru, distribusi, biaya, atau perubahan keamanan, hentikan bagian tersebut dan minta keputusan.

### 17.2 Efisiensi token dan workflow

- Jangan memasukkan seluruh PRD dan seluruh repo ke setiap prompt; baca bagian relevan setelah mengetahui tugas. Gunakan `rg`, `git status`, `git diff --stat`, targeted file reads, output build yang diringkas pada error terkait. Jangan membaca ulang DerivedData, binary, log besar atau file generated.
- Satu task = satu tujuan dan satu acceptance slice. Baca `docs/PROGRESS.md` sebelum memulai; gunakan ID FR/T untuk menyebut cakupan.
- Implementasi vertikal dari model/service → UI → test. Gunakan pattern yang sudah ada sebelum menambah abstraction. Jangan membuat service/interface hanya untuk terlihat modular.
- Gunakan command build/test yang relevan terlebih dahulu, lalu full regression pada gate phase. Jangan berulang kali menjalankan command sama tanpa perubahan atau alasan diagnosis.
- Simpan keputusan arsitektur yang penting sebagai ADR singkat: konteks, pilihan, alasan, tradeoff, test proof. Jangan menghasilkan dokumentasi duplikat yang membengkak.
- Jangan mengeluarkan ulang seluruh source code dalam chat jika Codex sudah mengedit file. Laporan akhir ringkas: perubahan, test, blocker, next action.

### 17.3 Buat `AGENTS.md` ringkas dari template berikut

PRD.md tidak selalu otomatis dibaca Codex. Pada Phase 0, buat file `AGENTS.md` di root project. Jika sudah ada, merge secara hati-hati tanpa menghapus instruksi pemilik. Mulai sesi baru untuk memastikan instruksi terdeteksi. Berikut isi awal yang boleh disalin:

```markdown
# ClipDesk — Codex working rules

- Product spec: PRD.md. Read relevant sections before implementing; security and data integrity rules always apply.
- Read docs/PROGRESS.md and existing code before making changes. Work on the requested phase only.
- Native macOS: Swift 6, SwiftUI, AppKit, SwiftData local-only, CryptoKit/Keychain. Verify active Xcode and SDK; guard OS availability.
- No network/cloud/telemetry, no keyboard surveillance, no extra entitlements, no plaintext clipboard persistence. Capture opt-in and fail closed.
- Use synthetic fixtures only. Never expose workplace data, clipboard contents, keys, URLs or private filenames in logs, prompts or Git.
- Keep dependencies minimal; no external packages without approval. Do not bypass OS protections or modify global settings.
- Respect existing changes. Avoid unrelated refactors, destructive operations, and automatic commits/pushes.
- Build and test actual changes. Never claim unrun tests passed. Document failures, limitations and verification commands.
- Maintain docs/PROGRESS.md; update ADR only for significant decisions. Use targeted reads and concise reports to save tokens.
- Ask before scope/permission/security/distribution changes. Do not implement P1 until P0 is stable and approved.
```

### 17.4 Progress template

```markdown
# Development progress

Current phase: 0
Last verified build: NOT RUN
Target environment: see ENVIRONMENT.md

| Task / FR / Test | Status | Evidence / blocker |
|---|---|---|
| Phase 0 baseline | TODO | — |

## Decisions
- ...

## Tests actually executed
- command: ...
- result: PASS / FAIL / NOT RUN

## Known risks and next task
- ...
```

Status vocabulary: TODO, IN PROGRESS, BLOCKED, VERIFIED. VERIFIED berarti acceptance criteria dan test yang diperlukan benar-benar terpenuhi. Jangan memasukkan hasil clipboard nyata dalam evidence.

### 17.5 Prompt pertama untuk Codex (copy-paste)

```text
Baca PRD.md di root project ClipDesk, terutama bagian 1, 3, 4, 11, 15, 17.
Saya membuat aplikasi native macOS menu bar dengan Swift di MacBook Air M2.
Kerjakan Phase 0 saja. Periksa folder dan project yang sudah ada, jalankan preflight
non-destruktif, verifikasi Xcode/SDK/deployment target. Buat AGENTS.md ringkas dari
bagian 17 (merge jika sudah ada), docs/ENVIRONMENT.md dan docs/PROGRESS.md.
Jika project belum ada, gunakan cara native Xcode yang dapat diverifikasi; bila
pembuatan manual dibutuhkan, jelaskan langkahnya, jangan membuat project palsu.
Validasi baseline build dan lakukan spike kecil menu bar/global hotkey resmi,
Keychain, dan clipboard permission sesuai lingkungan uji; jangan membaca clipboard
pribadi tanpa persetujuan. Jangan implementasikan semua fitur atau meminta izin
Input Monitoring/Accessibility. Gunakan data sintetis dan tidak ada layanan cloud.
Berikan hasil build/test yang benar-benar dijalankan, file berubah, blocker,
keputusan yang diambil, dan checklist untuk Phase 1. Berhenti setelah Phase 0.
```

Prompt phase berikutnya:

```text
Lanjutkan ClipDesk hanya Phase [nomor] berdasarkan PRD.md, AGENTS.md, dan
PROGRESS.md. Verifikasi phase sebelumnya. Buat perubahan minimum yang memenuhi
FR/test terkait, jalankan build dan test aktual, jangan mengubah security invariant.
Catat hasil dan risiko. Jangan lanjut ke phase berikutnya tanpa instruksi saya.
```

## 18. Risiko dan keputusan terbuka

| Risiko / pertanyaan | Keputusan awal / mitigasi | Kapan diselesaikan |
|---|---|---|
| Versi macOS dan Xcode aktual belum diperiksa | Gunakan output preflight; macOS 14 target usulan | Phase 0 |
| SwiftUI MenuBarExtra vs AppKit status item | AppKit hosting baseline untuk global hotkey; spike dan ADR | Phase 0 |
| Hotkey API resmi pada SDK/sandbox | Validasi; click-to-open fallback; tidak meminta monitoring ketikan | Phase 0/5 |
| Pasteboard privacy behavior OS baru | Uji pada OS aktual; hormati izin, stop saat ditolak | Phase 0/1 |
| Source attribution tidak reliable | Unknown skip default, opsi eksplisit dengan peringatan; tidak menjamin filter | Phase 1/2 |
| Clipboard polling dapat melewatkan copy cepat | Dokumentasikan; ukur interval vs battery | Phase 2/6 |
| Format Excel proprietary | Preserve format allowlisted saja; uji target aplikasi | Phase 2/6 |
| Crypto/Keychain signing dan recovery | Isolated test, stable identity; fail closed | Phase 1/6 |
| RAM <50 MB dan app <20 MB | Stretch target, profiling release build | Phase 6 |
| OS minimum 14 dan Intel | Jangan mengklaim support tanpa tes perangkat/OS yang sesuai | Phase 6 |
| Kebijakan Head Office belum diketahui | Data sintetis; persetujuan IT sebelum penggunaan nyata | Sebelum pilot |
| Nama, branding, bundle ID, akun developer | Nama sementara; pemilik menentukan sebelum distribusi | Phase 0/6 |
| Backup/Touch ID | P1, tidak wajib V1; tidak menyimpan data cloud default | Setelah P0 |

**Keputusan final yang diperlukan sebelum pilot:** persetujuan IT dan data classification, target OS pengguna sebenarnya, metode distribusi, batas retention yang sesuai kebijakan, serta hasil uji izin dan Keychain. Jika kebijakan melarang clipboard capture, gunakan mode koleksi manual hanya bila diizinkan atau jangan gunakan aplikasi di perangkat tersebut.

## 19. Referensi teknis

Referensi resmi untuk memverifikasi API, kompatibilitas SDK dan implementasi; Codex harus mencocokkan dengan Xcode aktif, bukan menyalin API tanpa availability guard.

- Apple — Xcode SDK and system requirements: https://developer.apple.com/xcode/system-requirements/
- Apple — Running code on a specific platform or OS version: https://developer.apple.com/documentation/xcode/running-code-on-a-specific-version/
- Apple — MenuBarExtra: https://developer.apple.com/documentation/swiftui/menubarextra
- Apple — NSStatusItem: https://developer.apple.com/documentation/appkit/nsstatusitem
- Apple — NSPopover: https://developer.apple.com/documentation/appkit/nspopover
- Apple — NSPasteboard: https://developer.apple.com/documentation/appkit/nspasteboard
- Apple — NSPasteboard changeCount: https://developer.apple.com/documentation/appkit/nspasteboard/changecount
- Apple — NSPasteboard AccessBehavior: https://developer.apple.com/documentation/appkit/nspasteboard/accessbehavior-swift.enum
- Apple — SwiftData ModelContainer: https://developer.apple.com/documentation/swiftdata/modelcontainer
- Apple — CryptoKit AES.GCM: https://developer.apple.com/documentation/cryptokit/aes/gcm
- Apple — Keychain APIs and implementations: https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains
- Apple — Storing CryptoKit keys in Keychain: https://developer.apple.com/documentation/cryptokit/storing-cryptokit-keys-in-the-keychain
- Apple — ServiceManagement SMAppService: https://developer.apple.com/documentation/servicemanagement/smappservice
- Apple — Liquid Glass custom views: https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views
- Apple — App Sandbox: https://developer.apple.com/documentation/security/app-sandbox
- Apple — Notarizing macOS software: https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution
- Apple — Developer Program: https://developer.apple.com/programs/
- OpenAI — Codex custom instructions with AGENTS.md: https://learn.chatgpt.com/docs/agent-configuration/agents-md
- NSPasteboard.org — konvensi pasteboard types komunitas (bukan standar keamanan wajib OS): https://nspasteboard.org/

---

**Akhir dokumen.** Prioritas: keamanan, keutuhan data, kecepatan, lalu fitur tambahan. Produk dinyatakan siap digunakan setelah seluruh P0 diverifikasi pada Mac dan penggunaan data kantor disetujui, bukan hanya setelah UI terlihat selesai.
