# Environment pengembangan

Pemeriksaan 5 Desember 2026, WIB.

| Pemeriksaan | Hasil |
|---|---|
| `system_profiler SPHardwareDataType` dan `uname -m` | MacBook Air Mac14,2, Apple M2, RAM 16 GB, arm64 |
| `sw_vers` | macOS 27.0.1 (26A434) |
| `xcode-select -p` | `/Applications/Xcode.app/Contents/Developer` |
| `xcodebuild -version` | Xcode 27.2 (27B52) |
| `xcodebuild -checkFirstLaunchStatus` | Exit 0 |
| `xcrun --find swift` | `/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift` |
| `swift --version` dan `xcrun swift --version` | Apple Swift 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1), swift-driver 1.168.6, target default arm64-apple-macosx27.0.0 |
| `xcrun --sdk macosx --show-sdk-version` dan `xcodebuild -showsdks` | SDK macOS 27.2 (`macosx27.2`), di `/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX27.2.sdk` |
| `git --version` | 2.54.0 (Apple Git-157). Folder awal hanya berisi PRD.md, tanpa repo Git atau project Xcode. |
| `df -h .` | 13 GiB tersedia, volume 94% terpakai saat preflight |

Project menggunakan Swift language mode 6.0, SDK aktif, target arm64 dan deployment target 14.0. Runtime yang tersedia untuk pengujian adalah macOS 27.0.1. Build artefak dan log lokal memakai `.build/`.
