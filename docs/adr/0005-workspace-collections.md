# ADR 0005 — Koleksi permanen dan pencarian lokal

Ditetapkan 5 Desember 2026.

- Skema SwiftData v4 menambah folder dan item koleksi. Nama, judul, catatan, jenis, preview dan isi dienkripsi dengan purpose AAD yang sesuai. HMAC nama folder memakai domain terpisah untuk pemeriksaan unik. ID, hubungan folder, waktu pembaruan, ukuran dan flag favorit tetap metadata struktural.
- Umum adalah folder implisit tanpa ID. Hapus folder dapat memindahkan isinya ke Umum, atau menghapus setelah pengguna mengonfirmasi jumlah item. Pemeriksaan jumlah dan mutasi dilakukan dalam satu operasi actor.
- Simpan dari riwayat membuat blob ciphertext mandiri. Retensi riwayat dan sweep terpisah dari koleksi. Biayanya tambahan ruang untuk payload duplikat. Kuota koleksi adalah 1 GiB dan 2.000 item, tanpa eviction otomatis. Saat isi berubah, blob baru disiapkan sebelum referensi diubah, lalu blob lama dihapus. Perubahan judul, catatan, favorit, dan folder tidak menulis ulang original.
- Pencarian berjalan lokal dalam batch dan memeriksa pembatalan. Pencarian mempertahankan spasi dan Unicode payload saat restore. Nama, judul dan teks dinormalisasi hanya selama pencarian. Query, cache hasil, dan indeks plaintext tidak dibuat di disk. Pengurutan nama mendekripsi judul ke RAM secara sementara. Isi gambar tidak di-OCR.
- Tautan manual menerima HTTP(S). Template adalah teks literal. Mengedit metadata item hasil capture berformat, gambar, atau multi-item mempertahankan original. Gambar dapat disimpan dari riwayat atau ditambahkan dengan aksi clipboard eksplisit, dengan filter marker dan izin OS tetap berlaku.
