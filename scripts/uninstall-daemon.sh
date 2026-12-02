#!/bin/zsh
set -euo pipefail

if [[ "$EUID" -ne 0 ]]; then
  exec sudo "$0" "$@"
fi

PLIST_DEST="/Library/LaunchDaemons/guru.shd.alya.daemon.plist"
DAEMON_DEST="/usr/local/libexec/dots-companion-daemon"

/usr/bin/pmset -a disablesleep 0 2>/dev/null || true
launchctl bootout system/guru.shd.alya.daemon 2>/dev/null || true
rm -f "$PLIST_DEST" "$DAEMON_DEST" /var/run/dots-companion.sock /usr/local/bin/dots-led /usr/local/bin/codex-led
echo "dots-companion-daemon uninstalled and sleep restored."
