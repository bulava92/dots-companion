#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
GW_SRC="$ROOT_DIR/gateway"
RUNTIME_BASE="$HOME/.config/dots-companion"
RUNTIME_DIR="$RUNTIME_BASE/gateway"
APP_DIR="$RUNTIME_DIR/DotsGateway.app"
AGENTS_DIR="$HOME/Library/LaunchAgents"
GW_LABEL="guru.shd.dots.gateway"
TUNNEL_LABEL="guru.shd.dots.tunnel"
PORT="${DOTS_GATEWAY_PORT:-18766}"
if [[ -n "${DOTS_GATEWAY_SIGN_IDENTITY:-}" ]]; then
  SIGN_ID="$DOTS_GATEWAY_SIGN_IDENTITY"
else
  AUTO_SIGN="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/ {print $2; exit}')"
  SIGN_ID="${AUTO_SIGN:--}"
fi
UID_NUM="$(id -u)"

if [[ "$EUID" -eq 0 ]]; then
  echo "Run install-gateway.sh as your regular macOS user (not root)." >&2
  exit 1
fi

umask 077
mkdir -p "$RUNTIME_BASE" "$RUNTIME_DIR" "$AGENTS_DIR"
chmod 700 "$RUNTIME_BASE" "$RUNTIME_DIR"

echo "Building DotsGateway (Swift release)..."
(cd "$GW_SRC" && swift build -c release)

echo "Building reminderkit-tree helper..."
HELPER_TMP="$(mktemp "$RUNTIME_DIR/.reminderkit-tree.XXXXXX")"
/usr/bin/xcrun clang -fobjc-arc -Wall -Wextra -framework Foundation \
  "$GW_SRC/helper/reminderkit_tree.m" -o "$HELPER_TMP"
chmod 700 "$HELPER_TMP"

echo "Assembling DotsGateway.app..."
STAGE_APP="$RUNTIME_DIR/.DotsGateway.stage.app"
rm -rf "$STAGE_APP"
mkdir -p "$STAGE_APP/Contents/MacOS" "$STAGE_APP/Contents/Resources" "$STAGE_APP/Contents/Helpers"
cp "$GW_SRC/.build/release/eventkit-reminders-prototype" "$STAGE_APP/Contents/MacOS/DotsGateway"
chmod 700 "$STAGE_APP/Contents/MacOS/DotsGateway"
mv "$HELPER_TMP" "$STAGE_APP/Contents/Helpers/reminderkit-tree"
chmod 700 "$STAGE_APP/Contents/Helpers/reminderkit-tree"
cp "$GW_SRC/resources/DotsGateway.icns" "$STAGE_APP/Contents/Resources/DotsGateway.icns"

cat > "$STAGE_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleName</key>
  <string>DotsGateway</string>
  <key>CFBundleDisplayName</key>
  <string>DotsGateway</string>
  <key>CFBundleIconFile</key>
  <string>DotsGateway.icns</string>
  <key>CFBundleIdentifier</key>
  <string>guru.shd.dots.gateway</string>
  <key>CFBundleExecutable</key>
  <string>DotsGateway</string>
  <key>CFBundleVersion</key>
  <string>7</string>
  <key>CFBundleShortVersionString</key>
  <string>0.7.0</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSDesktopFolderUsageDescription</key>
  <string>DotsGateway reads files from your Desktop only when you ask.</string>
  <key>NSDocumentsFolderUsageDescription</key>
  <string>DotsGateway reads documents only when you ask.</string>
  <key>NSDownloadsFolderUsageDescription</key>
  <string>DotsGateway reads files in Downloads only when you ask.</string>
  <key>NSFileProviderDomainUsageDescription</key>
  <string>DotsGateway reads selected iCloud Drive information without downloading files.</string>
  <key>NSRemindersFullAccessUsageDescription</key>
  <string>DotsGateway reads and changes reminders only in the lists you approve.</string>
  <key>NSCalendarsUsageDescription</key>
  <string>DotsGateway reads and manages Apple Calendar events when you ask and reminds you before upcoming events.</string>
  <key>NSCalendarsFullAccessUsageDescription</key>
  <string>DotsGateway reads and manages Apple Calendar events when you ask and reminds you before upcoming events.</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>DotsGateway reads and controls the already-open Music player only when you ask.</string>
</dict>
</plist>
PLIST
chmod 600 "$STAGE_APP/Contents/Info.plist"

/usr/bin/codesign --force --deep --sign "$SIGN_ID" "$STAGE_APP"
/usr/bin/codesign --verify --deep --strict "$STAGE_APP"

# Ensure minimal default tokens & config exist on fresh installs (preserve existing!)
gen_token() {
  local target="$1"
  if [[ ! -f "$target" ]]; then
    openssl rand -base64 32 | tr '+/' '-_' | tr -d '=' > "$target"
    chmod 600 "$target"
  fi
}

gen_token "$RUNTIME_DIR/mcp-token"
gen_token "$RUNTIME_DIR/mcp-rich-token"
gen_token "$RUNTIME_DIR/mcp-music-token"
gen_token "$RUNTIME_DIR/mcp-files-token"
gen_token "$RUNTIME_DIR/mcp-diagnostics-token"
gen_token "$RUNTIME_DIR/mcp-companion-token"
gen_token "$RUNTIME_DIR/mcp-chat-delete-token"

for list_file in lists.json rich-read-lists.json write-lists.json chat-delete-lists.json; do
  if [[ ! -f "$RUNTIME_DIR/$list_file" ]]; then
    printf '[]\n' > "$RUNTIME_DIR/$list_file"
    chmod 600 "$RUNTIME_DIR/$list_file"
  fi
done

if [[ ! -f "$RUNTIME_DIR/file-aliases.json" ]]; then
  printf '{"downloads":"%s/Downloads"}\n' "$HOME" > "$RUNTIME_DIR/file-aliases.json"
  chmod 600 "$RUNTIME_DIR/file-aliases.json"
fi

# Stop legacy LaunchAgents if present
for legacy in \
  org.shd.remindersbridge.local \
  org.shd.alyagateway.reminders-mcp \
  org.shd.alyagateway.sites-reminders \
  su.shd.alya-gateway.openai-tunnel
do
  lp="$AGENTS_DIR/$legacy.plist"
  if [[ -f "$lp" ]]; then
    launchctl bootout "gui/$UID_NUM" "$lp" 2>/dev/null || true
    rm -f "$lp"
  fi
done

# Remove legacy Python bridge files from runtime dir
rm -f "$RUNTIME_DIR"/{launch.py,local_bridge.py,rich_api.py,music_gateway.py,local_secrets.py,ancillary.py,file_scope.py,mac_diagnostics.py,queue_store.py,local_check.py,reminderkit-tree,settings.json,token,bridge-rich-token,bridge-music-token,bridge-files-token,bridge-diagnostics-token}
rm -rf "$RUNTIME_DIR/__pycache__"

# Stop current gateway before swapping bundle
GW_PLIST="$AGENTS_DIR/$GW_LABEL.plist"
launchctl bootout "gui/$UID_NUM" "$GW_PLIST" 2>/dev/null || true
rm -rf "$APP_DIR"
mv "$STAGE_APP" "$APP_DIR"

cat > "$GW_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$GW_LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$APP_DIR/Contents/MacOS/DotsGateway</string>
    <string>--serve</string>
    <string>--port</string>
    <string>$PORT</string>
  </array>
  <key>WorkingDirectory</key>
  <string>$RUNTIME_DIR</string>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>ThrottleInterval</key>
  <integer>5</integer>
  <key>ProcessType</key>
  <string>Background</string>
  <key>StandardOutPath</key>
  <string>/dev/null</string>
  <key>StandardErrorPath</key>
  <string>/dev/null</string>
</dict>
</plist>
PLIST
chmod 600 "$GW_PLIST"
launchctl bootstrap "gui/$UID_NUM" "$GW_PLIST"

# Install OpenAI Tunnel LaunchAgent if profile + tunnel-client exist
TUNNEL_PROFILE="$RUNTIME_DIR/openai-tunnel/profile.yaml"
TUNNEL_BIN="/opt/homebrew/opt/tunnel-client/bin/tunnel-client"
TUNNEL_PLIST="$AGENTS_DIR/$TUNNEL_LABEL.plist"
if [[ -f "$TUNNEL_PROFILE" && -x "$TUNNEL_BIN" ]]; then
  launchctl bootout "gui/$UID_NUM" "$TUNNEL_PLIST" 2>/dev/null || true
  cat > "$TUNNEL_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$TUNNEL_LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/env</string>
    <string>-i</string>
    <string>HOME=$HOME</string>
    <string>PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    <string>$TUNNEL_BIN</string>
    <string>run</string>
    <string>--profile-file</string>
    <string>$TUNNEL_PROFILE</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>ThrottleInterval</key>
  <integer>30</integer>
  <key>StandardOutPath</key>
  <string>/dev/null</string>
  <key>StandardErrorPath</key>
  <string>/dev/null</string>
</dict>
</plist>
PLIST
  chmod 600 "$TUNNEL_PLIST"
  launchctl bootstrap "gui/$UID_NUM" "$TUNNEL_PLIST"
fi

echo "DotsGateway installed and running on 127.0.0.1:$PORT ($GW_LABEL)."
