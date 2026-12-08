#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DAEMON_BIN_SRC="$ROOT_DIR/Dots Companion.app/Contents/Helpers/dots-companion-daemon"
DAEMON_DEST="/usr/local/libexec/dots-companion-daemon"
PLIST_DEST="/Library/LaunchDaemons/guru.shd.alya.daemon.plist"

if [[ ! -x "$DAEMON_BIN_SRC" ]]; then
  echo "Building dots-companion-daemon..."
  mkdir -p "$ROOT_DIR/Dots Companion.app/Contents/Helpers"
  clang -O2 -target arm64-apple-macosx14.0 -c "$ROOT_DIR/Daemon/SMCHelper.c" -o /tmp/dots-smc-helper.o
  swiftc -O -target arm64-apple-macosx14.0 \
    -import-objc-header "$ROOT_DIR/Daemon/SMCHelper.h" \
    "$ROOT_DIR/Daemon/dots-system-daemon.swift" /tmp/dots-smc-helper.o \
    -framework IOKit -framework Foundation \
    -o "$DAEMON_BIN_SRC"
  rm -f /tmp/dots-smc-helper.o
  codesign --force --sign - "$DAEMON_BIN_SRC"
fi

if [[ "$EUID" -ne 0 ]]; then
  echo "Installing system helper requires administrator privileges."
  exec sudo "$0" "$@"
fi

mkdir -p /usr/local/libexec /usr/local/bin
install -m 0755 -o root -g wheel "$DAEMON_BIN_SRC" "$DAEMON_DEST"
if [[ -f "$ROOT_DIR/scripts/dots-led" ]]; then
  install -m 0755 -o root -g wheel "$ROOT_DIR/scripts/dots-led" /usr/local/bin/dots-led
fi
if [[ -f "$ROOT_DIR/scripts/codex-led" ]]; then
  install -m 0755 -o root -g wheel "$ROOT_DIR/scripts/codex-led" /usr/local/bin/codex-led
fi

cat > "$PLIST_DEST" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>guru.shd.alya.daemon</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/local/libexec/dots-companion-daemon</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>ProcessType</key>
  <string>Interactive</string>
  <key>StandardOutPath</key>
  <string>/var/log/dots-companion-daemon.log</string>
  <key>StandardErrorPath</key>
  <string>/var/log/dots-companion-daemon.log</string>
</dict>
</plist>
PLIST

chown root:wheel "$PLIST_DEST"
chmod 0644 "$PLIST_DEST"

launchctl bootout system/guru.shd.alya.daemon 2>/dev/null || true
launchctl bootstrap system "$PLIST_DEST"
launchctl kickstart -k system/guru.shd.alya.daemon

echo "dots-companion-daemon installed and running."
