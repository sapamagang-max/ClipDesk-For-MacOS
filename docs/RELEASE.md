# ClipDesk 0.1.0 (1) · Rilis pengembangan lokal

Kandidat universal terbaru berada di `.build/ClipDesk-0.1.0-universal-development.zip`. Gatekeeper menolak kandidat Apple Development untuk rilis eksternal. Lihat [audit kandidat universal](PROGRESS.md#audit-kandidat-universal--6-desember-2026).

Paket Fase 6 sebelumnya dibuat untuk Apple silicon pada MacBook Air M2 dengan macOS 27.0.1 dan Xcode 27.2. Artefak lokal berada di `.build/ClipDesk-0.1.0-arm64.xcarchive` dan `.build/ClipDesk-0.1.0-arm64-local.zip`. Petunjuk menjalankan ada di [README](../README.md).

## Changelog

- Riwayat clipboard opt-in untuk teks, tautan, representasi tabel atau rich text yang didukung, serta gambar yang lolos batas format dan ukuran.
- Koleksi lokal dengan folder, favorit, template statis dan pencarian. Item koleksi bertahan saat riwayat dihapus. Menyalin selalu tersedia untuk item valid. Paste langsung bersifat opsional dan memerlukan izin macOS.
- Pengaturan untuk retensi, privasi, shortcut, dan login item. Panel dan Pengaturan menyesuaikan lebar area tampilan. Fase 6 menambah verifikasi release, fixture migrasi dan benchmark tanpa mengubah format penyimpanan.

## Privasi

Perekaman riwayat memerlukan persetujuan dan aksi pengguna. ClipDesk memproses data secara lokal dan tidak menggunakan cloud, telemetry, atau pembaruan jaringan. Isi, judul, catatan, nama folder dan thumbnail disimpan terenkripsi. Metadata minimum seperti waktu, ukuran, dan status favorit dapat disimpan tanpa enkripsi payload. Kunci berada di Data Protection Keychain.

Marker clipboard yang terlindungi dan aplikasi yang dikecualikan dilewati. Filter heuristik membantu melewati kata sandi, OTP dan token, tetapi konten sensitif masih dapat lolos. Pengguna dapat menjeda atau mencabut persetujuan dari panel. Retensi bawaan riwayat adalah tujuh hari, hingga 2.000 item dan 500 MiB. Batas dapat diubah di Pengaturan. **Hapus riwayat** mempertahankan koleksi. **Hapus semua data** menghapus data dan kunci setelah konfirmasi. Jika kunci lama hilang, aplikasi memblokir pembukaan data dan mempertahankan berkas yang ada.

## Distribusi dan lisensi

Lisensi distribusi belum ditetapkan oleh pemilik. Paket Apple Development digunakan pada Mac pengembangan ini. Untuk distribusi eksternal, pemilik perlu memilih lisensi dan menyetujui metode distribusi. Distribusi langsung melalui Developer ID memerlukan signing yang sesuai, notarization, dan uji Gatekeeper pada paket sebenarnya. [Panduan distribusi Apple](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

## Verifikasi

Lihat [laporan Fase 6](PROGRESS.md#phase-6--hardening--release--partial) untuk hasil pengujian, benchmark, dan batas dukungan.
