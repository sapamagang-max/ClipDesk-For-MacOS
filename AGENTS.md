# ClipDesk — Aturan kerja Codex

- Gunakan PRD.md sebagai spesifikasi utama. Baca bagian yang relevan, docs/PROGRESS.md, dan kode yang ada. Kerjakan hanya fase yang diminta berdasarkan acceptance criteria FR/T.
- Gunakan Swift 6, SwiftUI, AppKit, SwiftData lokal, CryptoKit, dan Keychain. Periksa Xcode/SDK aktif, dokumentasi resmi Apple, dan availability API. Utamakan UI native dan kerja ringan saat idle.
- Pertahankan Hardened Runtime dan signing (App Sandbox dilepas atas persetujuan pemilik pada build pribadi lokal untuk otorisasi Proxy Switcher; lihat ADR 0009). Capture wajib opt-in, fail closed, dan bebas penyimpanan payload plaintext. Hormati izin OS. Gunakan API publik tanpa pemantauan ketikan, jaringan, cloud, atau telemetry.
- Gunakan fixture sintetis dan storage uji terisolasi. Jangan akses general pasteboard pribadi tanpa persetujuan. Jaga payload, kredensial, dan data kantor dari log, prompt, dan Git.
- Pilih implementasi sederhana dan perubahan kecil. Minta persetujuan untuk scope, dependency, izin, keamanan, kehilangan data, biaya, atau distribusi. Pertahankan perubahan pemilik dan konfigurasi global. Commit, push, dan publish memerlukan instruksi pemilik.
- Jalankan build dan pengujian relevan. Catat command, hasil aktual, kendala, dan langkah berikutnya di docs/PROGRESS.md. Gunakan VERIFIED hanya untuk kriteria yang teruji.
- Baca file dan log secara terarah. Simpan ADR singkat untuk keputusan penting, hindari dokumentasi duplikat, dan tunggu instruksi sebelum memulai fase berikutnya atau P1.
