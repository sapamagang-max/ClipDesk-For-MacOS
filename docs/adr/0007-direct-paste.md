# ADR 0007 — Opsi paste langsung

Ditetapkan 5 Desember 2026 setelah persetujuan pemilik.

- Paste langsung default OFF. Pengguna menekan tombol permintaan izin dan mengaktifkan opsi melalui Pengaturan. App memakai izin Core Graphics untuk mengirim satu pasangan ⌘V per klik/Enter. Tombol Salin tetap melakukan restore saja. App Sandbox tetap aktif. Tidak ada event tap, pembacaan ketikan, atau inspeksi AX terhadap konten aplikasi. [Apple CGRequestPostEventAccess](https://developer.apple.com/documentation/coregraphics/cgrequestposteventaccess%28%29)
- Ketika panel dibuka, ClipDesk mencatat aplikasi yang sedang fokus sebagai tujuan. Setelah penulisan clipboard sukses dan panel tutup, pengiriman hanya terjadi bila aplikasi itu masih hidup dan di foreground, token clipboard masih sama, izin masih tersedia, serta secure event input nonaktif. Pergantian tujuan atau perubahan clipboard membatalkan pengiriman. App hanya bisa mengetahui bahwa event dikirim. Posisi caret dalam aplikasi dan penerimaan paste tidak dapat dijamin oleh API sandbox. [Apple Developer Technical Support](https://developer.apple.com/forums/thread/848711)
- Pembukaan ulang panel, suspend sesi, dan quit membatalkan pengiriman tertunda. Clipboard tidak dipulihkan otomatis setelah paste karena hal itu dapat menimpa salinan yang baru dibuat pengguna.
