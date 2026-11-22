#!/bin/bash
# Installe le serveur de rapports de MetalHorizon sur ce Mac : un agent de votre session (LaunchAgent), qui démarre
# avec elle, n'écoute que sur 127.0.0.1:47811 et range les rapports dans ~/MetalHorizon Reports. macOS l'annonce
# dans Réglages Système › Général › Ouverture et éléments en arrière-plan. Pour l'enlever : uninstall.sh.
#   bash tools/reports-receiver/install.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PORT="${PORT:-47811}"
ROOT="${REPORTS_DIR:-$HOME/MetalHorizon Reports}"
BIN="$HOME/Library/Application Support/MetalHorizon Reports"
LABEL=com.metalhorizon.reports
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

echo "== construction"
swift build -c release --package-path "$HERE"
mkdir -p "$BIN" "$HOME/Library/LaunchAgents"; mkdir -p -m 700 "$ROOT"; chmod 700 "$ROOT"   # the players' reports: this user only
install -m 755 "$HERE/.build/release/metalhorizon-reports" "$BIN/metalhorizon-reports"
"$BIN/metalhorizon-reports" key --dir "$ROOT" > /dev/null   # la clé, créée une fois (ROOT/.receiver-key)

xml() { python3 -c 'import html, sys; print(html.escape(sys.argv[1]))' "$1"; }
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array>
    <string>$(xml "$BIN/metalhorizon-reports")</string><string>serve</string>
    <string>--port</string><string>$PORT</string>
    <string>--dir</string><string>$(xml "$ROOT")</string>
    <string>--notify</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$(xml "$ROOT/receiver.log")</string>
  <key>StandardErrorPath</key><string>$(xml "$ROOT/receiver.log")</string>
</dict></plist>
EOF
echo "== démarrage"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
sleep 1
KEY="$("$BIN/metalhorizon-reports" key --dir "$ROOT")"
if curl -fsS -H "X-MetalHorizon-Key: $KEY" "http://127.0.0.1:$PORT/v1/ping" > /dev/null; then
    echo "Le serveur répond sur 127.0.0.1:$PORT. Les rapports arriveront dans : $ROOT (ouvrez index.html)."
else
    echo "STOP: le serveur ne répond pas : voir $ROOT/receiver.log"; exit 1
fi
cat <<EOF

Ensuite, une fois (README.md, « Le rendre joignable ») :
  1. Installez Tailscale (https://tailscale.com/download/mac), connectez-vous, puis :
       tailscale funnel --bg $PORT
     Il affiche l'adresse publique de ce Mac, https://<nom>.<tailnet>.ts.net
  2. Donnez-la à l'app :
       "$BIN/metalhorizon-reports" endpoint https://<nom>.<tailnet>.ts.net --write app/report-endpoint.json
     puis construisez l'app (app/build-app.sh) : elle enverra les rapports à ce Mac.
EOF
