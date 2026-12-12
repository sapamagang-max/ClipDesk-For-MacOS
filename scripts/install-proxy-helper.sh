#!/bin/zsh
set -euo pipefail

LABEL="com.syaifullohrohmat.clipdesk.proxyhelper"
APP_HELPER="/Applications/ClipDesk.app/Contents/MacOS/ClipDeskProxyHelper"
DEST_DIR="/Library/PrivilegedHelperTools"
DEST_BIN="${DEST_DIR}/${LABEL}"
DEST_PLIST="/Library/LaunchDaemons/${LABEL}.plist"

if [[ "${EUID}" -ne 0 ]]; then
  echo "Jalankan script ini dengan sudo: sudo $0 ${1:-}" >&2
  exit 1
fi

if [[ "${1:-}" == "--uninstall" ]]; then
  /bin/launchctl bootout "system/${LABEL}" 2>/dev/null || true
  /bin/rm -f "${DEST_PLIST}" "${DEST_BIN}"
  echo "ClipDeskProxyHelper berhasil dihapus dari sistem."
  exit 0
fi

if [[ ! -x "${APP_HELPER}" ]]; then
  echo "Helper tidak ditemukan di ${APP_HELPER}. Pastikan ClipDesk.app sudah dipasang di /Applications." >&2
  exit 1
fi

/usr/bin/codesign --verify --strict --verbose=1 "${APP_HELPER}"

/bin/mkdir -p "${DEST_DIR}"
/usr/sbin/chown root:wheel "${DEST_DIR}"
/bin/chmod 755 "${DEST_DIR}"

/bin/cp -f "${APP_HELPER}" "${DEST_BIN}"
/usr/sbin/chown root:wheel "${DEST_BIN}"
/bin/chmod 755 "${DEST_BIN}"

/bin/cat > "${DEST_PLIST}" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.syaifullohrohmat.clipdesk.proxyhelper</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Library/PrivilegedHelperTools/com.syaifullohrohmat.clipdesk.proxyhelper</string>
    </array>
    <key>MachServices</key>
    <dict>
        <key>com.syaifullohrohmat.clipdesk.proxyhelper</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

/usr/sbin/chown root:wheel "${DEST_PLIST}"
/bin/chmod 644 "${DEST_PLIST}"

/bin/launchctl bootout "system/${LABEL}" 2>/dev/null || true
/bin/launchctl bootstrap system "${DEST_PLIST}"
echo "ClipDeskProxyHelper berhasil dipasang dan aktif (${LABEL})."
