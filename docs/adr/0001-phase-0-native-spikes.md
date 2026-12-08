# ADR 0001 — Menu bar, hotkey, pasteboard, dan Keychain

Ditetapkan 5 Desember 2026. Cakupan mengikuti PRD §4, §11, dan §15.

## Menu bar

Gunakan satu `NSStatusItem` dan `NSPopover` transien dengan konten SwiftUI melalui `NSHostingController`. AppKit memberi titik masuk untuk toggle panel dari klik dan, kelak, dari hotkey. `MenuBarExtra(.window)` lebih ringkas untuk panel berbasis scene. Dokumentasi publiknya belum memberi jalur presentasi programatik yang dibutuhkan ClipDesk. AppKit menambah pengelolaan lifecycle status item dan popover. Baseline membuka panel hanya setelah aksi pengguna, memakai `LSUIElement`, dan menyediakan tombol Keluar.

Referensi [NSStatusItem](https://developer.apple.com/documentation/appkit/nsstatusitem), [NSPopover](https://developer.apple.com/documentation/appkit/nspopover), [MenuBarExtra](https://developer.apple.com/documentation/swiftui/menubarextra).

## Hotkey global

Kandidat Phase 5 adalah `RegisterEventHotKey` dari HIToolbox. Header `CarbonEvents.h` pada SDK 27.2 mendeklarasikan registrasi dan deregistrasi tanpa penanda deprecated. Spike terbatas pada registrasi non-eksklusif ⌘⇧V dan pelepasan segera dari proses uji sandboxed. Sukses registrasi non-eksklusif bisa terjadi saat shortcut yang sama terdaftar di aplikasi lain. Pengiriman saat aplikasi lain aktif dan deteksi konflik lintas aplikasi masih terbuka. Gunakan klik menu bar sebagai jalur utama baseline. Pantau hanya kombinasi yang didaftarkan saat implementasi kelak, sesuai batas izin PRD.

Referensi `HIToolbox/Headers/CarbonEvents.h` dari SDK aktif.

## Izin pasteboard

`NSPasteboard.accessBehavior` tersedia mulai macOS 15.4. Pada API itu, akses programatik ke general pasteboard pada perilaku default dapat memicu prompt. Siapkan availability guard untuk 14.0. Pada fondasi capture, pertahankan opt-in aplikasi terpisah dari keputusan OS dan hentikan percobaan otomatis ketika akses ditolak. Uji sekarang hanya memakai `NSPasteboard.withUniqueName()` dengan fixture sintetis dan melepas board setelah tes. Prompt, penolakan, dan retry pada general pasteboard masih memerlukan sesi uji yang disetujui.

Referensi [NSPasteboard.AccessBehavior](https://developer.apple.com/documentation/appkit/nspasteboard/accessbehavior-swift.enum).

## Keychain

Gunakan kandidat `SecItem` dengan data protection Keychain, item per aplikasi/pengguna dan sinkronisasi mati. Spike menguji fixture 32 byte dengan service khusus pengujian dan akun UUID unik. Pada signing lokal ad hoc, `SecItemAdd` mengembalikan `errSecMissingEntitlement` (−34018). Ulangi round trip dengan bundle ID stabil dan signing/provisioning yang dipilih pemilik. Pertahankan fail closed bila akses kunci tidak tersedia.

Referensi [Apple TN3137](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains).

Hasil build dan tes aktual ada di [progres](../PROGRESS.md).
