# ADR 0002 — Kunci dan penyimpanan lokal terenkripsi

Ditetapkan 5 Desember 2026 untuk Phase 1.

- Simpan dua kunci acak 256-bit sebagai satu item Data Protection Keychain. Operasi insert bersifat atomik dan tidak menimpa item yang sudah ada. Gunakan scope aplikasi, tanpa sinkronisasi dan hanya saat perangkat terbuka. Jika store atau sidecar sudah ada, hentikan pembukaan saat kunci hilang. Mock hanya dikompilasi ke target XCTest. [Apple TN3137](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)
- CryptoKit AES-GCM memakai nonce yang dihasilkan API. Envelope v1 mengikat UUID, purpose, format version, dan key version melalui AAD. Fingerprint memakai HMAC-SHA256 dengan kunci tersendiri. Store seal terenkripsi memeriksa kedua kunci saat store dibuka.
- SwiftData memakai skema v1, migration plan eksplisit, dan CloudKit `.none`. Repository adalah satu pemilik context untuk operasi aplikasi. Pembukaan store dan akses Keychain berjalan di luar main actor. Model awal hanya menyimpan UUID dan envelope berukuran terbatas. Schema berikutnya perlu migration stage dan fixture tersendiri. [Konfigurasi lokal SwiftData](https://developer.apple.com/documentation/swiftdata/modelconfiguration/cloudkitdatabase-swift.struct/none)
- Batas bukti fase ini mencakup ciphertext pada disk dan autentikasi record individual. Seal tidak mendeteksi penghapusan atau rollback semua file oleh pihak yang sudah punya akses ke container. SQLite masih memperlihatkan metadata struktur. Plaintext dapat berada sementara di RAM.
