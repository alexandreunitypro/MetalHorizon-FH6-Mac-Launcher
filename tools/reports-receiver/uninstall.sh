#!/bin/bash
# Arrête le serveur de rapports et retire son agent. Les rapports reçus restent dans ~/MetalHorizon Reports ; l'agent
# et le programme vont à la Corbeille.
#   bash tools/reports-receiver/uninstall.sh
set -euo pipefail
LABEL=com.metalhorizon.reports
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
BIN="$HOME/Library/Application Support/MetalHorizon Reports"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
stamp="$(date +%Y%m%d-%H%M%S)"
[ -f "$PLIST" ] && mv "$PLIST" "$HOME/.Trash/$LABEL-$stamp.plist"
[ -d "$BIN" ] && mv "$BIN" "$HOME/.Trash/MetalHorizon Reports (programme) $stamp"
echo "Serveur arrêté. Les rapports sont toujours dans ~/MetalHorizon Reports."
echo "Si Tailscale Funnel le rendait public : tailscale funnel --https=443 off"
