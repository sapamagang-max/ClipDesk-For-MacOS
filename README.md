# ClipDesk

ClipDesk menyimpan riwayat dan koleksi clipboard secara lokal di menu bar macOS. Build pengembangan lokal 0.1.0 (1) diuji pada MacBook Air M2 dengan macOS 27.0.1. Target deployment proyek adalah macOS 14.0. Dukungan runtime macOS 14 masih menunggu pengujian.

## Menjalankan di Mac pengembangan

1. Keluar dari ClipDesk jika masih berjalan.
2. Buka `ClipDesk.xcodeproj` di Xcode, pilih scheme **ClipDesk** dan tujuan **My Mac**, lalu tekan **⌘R**. Untuk build Release lokal Fase 6, ekstrak `.build/ClipDesk-0.1.0-arm64-local.zip` dan buka `ClipDesk.app` hasil ekstraksi.
3. Klik ikon ClipDesk di menu bar. **Gunakan koleksi saja** memungkinkan membuat item manual. Untuk perekaman otomatis, setujui riwayat dan aktifkan **Izinkan sumber yang tidak dikenal dan rekam otomatis** di kontrol perekaman Riwayat. Periksa izin clipboard macOS dari panel jika diminta. ClipDesk melanjutkan perekaman setelah Mac aktif kembali selama jeda manual sedang nonaktif. Untuk membuka ClipDesk otomatis setelah login, aktifkan **Pengaturan → Umum → Jalankan saat login → Aktifkan**.

Jika muncul kesalahan Keychain, cek identitas signing dan bundle ID di **Signing & Capabilities**. Gunakan konfigurasi pengembangan yang sudah ditetapkan pada Mac ini. Jika macOS menolak menjalankan paket, uji dari Xcode dengan signing pengembangan yang valid.

## Status rilis

Paket tersebut ditandatangani dengan Apple Development untuk pengujian lokal. Rilis eksternal masih memerlukan persetujuan pemilik, penetapan lisensi, signing distribusi dan notarization. Penggunaan data kantor juga memerlukan persetujuan IT dan pemilik data.

- [Catatan rilis, privasi, dan verifikasi](docs/RELEASE.md)
- [Spesifikasi](PRD.md)
