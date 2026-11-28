#!/bin/bash
# MetalHorizon's Play for a local Windows EXE: starts a Windows program on Blackwell Engine through Wine + D3DMetal,
# without Xbox or Steam. The app passes these variables beside metalhorizon-common.sh's:
#   MH_CUSTOM_EXE     the .exe to launch (absolute path on this Mac)
#   MH_PREFIX         the Wine prefix (default: .metalhorizon-wine beside the EXE)
#   MH_GAME_LOG       file for the program's output (default <MH_LOGS>/game.log)
set -u
. "$(dirname "$0")/metalhorizon-common.sh"
ENGINE="${MH_ENGINE:?}"; D3DM="${MH_D3DMETAL:?}"; SHIM="${MH_SHIM:?}"
EXE="${MH_CUSTOM_EXE:?}"
LOGS="${MH_LOGS:-$HOME/Library/Logs/MetalHorizon}"
GAME_LOG="${MH_GAME_LOG:-$LOGS/game.log}"

[ -x "$ENGINE/bin/wine" ] || mh_fail "Blackwell Engine is not installed ($ENGINE)"
[ -f "$ENGINE/lib/libgnutls.30.dylib" ] || mh_fail "this engine has no GnuTLS of its own ($ENGINE/lib)"
[ -f "$EXE" ] || mh_fail "the EXE is not there: $EXE (moved, renamed, or the drive is not connected)"

EXE_DIR="$(cd "$(dirname "$EXE")" && pwd)"
EXE_NAME="$(basename "$EXE")"
PREFIX="${MH_PREFIX:-$EXE_DIR/.metalhorizon-wine}"

mh_engine_env
export WINEPREFIX="$PREFIX"
mh_game_env

if [ -n "${MH_DRY_RUN:-}" ]; then
    export -p | sed -n 's/^declare -x //p' | grep -E '^(CX_|WINE|D3DM_|MTL_|HB_|DYLD_|MVK_|VKD3D_|DXVK_|VK_|MH_ROUTE)' | sort
    echo "run: $ENGINE/bin/wine $EXE_NAME"
    echo "cwd: $EXE_DIR"
    exit 0
fi

echo "== MetalHorizon Play, local EXE, $(date '+%Y-%m-%d %H:%M:%S')"
echo "  engine: $("$ENGINE/bin/wine" --version 2>/dev/null) ($(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$ENGINE/metalhorizon.json" 2>/dev/null | head -1))"
echo "  D3DMetal: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$D3DM/external/D3DMetal.framework/Versions/A/Resources/Info.plist" 2>/dev/null)"
echo "  macOS $(sw_vers -productVersion), $(sysctl -n machdep.cpu.brand_string), $(( $(sysctl -n hw.memsize) / 1073741824 )) GB"
echo "  exe: $EXE"
mh_print_env

"$ENGINE/bin/wineserver" -k 2>/dev/null || true
mkdir -p "$PREFIX/drive_c/highball/logs" "$LOGS" "$(dirname "$GAME_LOG")" 2>/dev/null
: > "$GAME_LOG"
if [ ! -f "$PREFIX/system.reg" ]; then
    echo "== first start: setting up the Wine prefix (about a minute)"
    "$ENGINE/bin/wine" wineboot -i >> "$GAME_LOG" 2>&1 || echo "WARN: wineboot did not finish cleanly"
    "$ENGINE/bin/wineserver" -w 2>/dev/null || true
fi
mh_crash_to_log
cd "$EXE_DIR" || exit 1
echo "== program started ($EXE_NAME). Close its window or Ctrl-C to stop it."
"$ENGINE/bin/wine" "$EXE_NAME" >> "$GAME_LOG" 2>&1
CODE=$?
"$ENGINE/bin/wineserver" -w 2>/dev/null || true
echo "== program closed (exit $CODE)"
mh_tail_errors "$GAME_LOG"
exit "$CODE"
