# ADR 0008 — Tugas lokal

- Skema SwiftData V5 menambah tabel tugas melalui migrasi ringan dari V4. Setiap baris menyimpan UUID struktural dan envelope AES-GCM dengan domain autentikasi tersendiri. Judul, catatan, tanggal, prioritas, dan status berada di dalam envelope.
- Tugas dapat digunakan dalam mode Koleksi saja. Filter tanggal dan status berjalan di memori. Penyimpanan dibatasi 1.000 tugas dengan penghapusan eksplisit. Penghapusan riwayat clipboard dan retensinya tidak memengaruhi tugas. Reset semua data mencakup tugas.
