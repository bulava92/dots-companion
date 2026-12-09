#!/bin/zsh
set -euo pipefail

AGENTS_DIR="$HOME/Library/LaunchAgents"
RUNTIME_DIR="$HOME/.config/dots-companion/gateway"
UID_NUM="$(id -u)"

for label in \
  guru.shd.dots.gateway \
  guru.shd.dots.tunnel \
  org.shd.remindersbridge.local \
  org.shd.alyagateway.reminders-mcp \
  org.shd.alyagateway.sites-reminders \
  su.shd.alya-gateway.openai-tunnel
do
  plist="$AGENTS_DIR/$label.plist"
  if [[ -f "$plist" ]]; then
    launchctl bootout "gui/$UID_NUM" "$plist" 2>/dev/null || true
    rm -f "$plist"
  fi
done

rm -rf "$RUNTIME_DIR/DotsGateway.app"
echo "DotsGateway services stopped and app removed (tokens & lists preserved in $RUNTIME_DIR)."
