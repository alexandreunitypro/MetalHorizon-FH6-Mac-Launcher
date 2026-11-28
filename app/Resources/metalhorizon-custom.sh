#!/bin/bash
# MetalHorizon's Play for a preinstalled Forza Horizon 6: the same Blackwell Engine stack as the Xbox edition — both
# routes (D3DMetal, or the native Apple silicon engine), all its patches and graphics tuning — but pointed at a copy
# of the game the player already has (on this Mac or an external drive), with no Microsoft account, no download and no
# xodus-service. Whatever licensing that copy needs is its own files' business; MetalHorizon adds none.
# Besides metalhorizon-common.sh's variables:
#   MH_GAME       the folder that holds forzahorizon6.exe
#   MH_GAME_LOG   file for the game's output (default <MH_LOGS>/game.log)
#   MH_PREFIX     another Wine prefix (tests); default <game>/.metalhorizon-wine, or .metalhorizon-native on the native route
set -u
. "$(dirname "$0")/metalhorizon-common.sh"
ROUTE="${MH_ROUTE:-d3dmetal}"
if [ "$ROUTE" = native ]; then
    ENGINE="${MH_NATIVE:?}/engine"; D3DM=""; SHIM=""
else
    ENGINE="${MH_ENGINE:?}"; D3DM="${MH_D3DMETAL:?}"; SHIM="${MH_SHIM:?}"
fi
SOURCE="${MH_GAME:?}"
LOGS="${MH_LOGS:-$HOME/Library/Logs/MetalHorizon}"
GAME_LOG="${MH_GAME_LOG:-$LOGS/game.log}"

if [ "$ROUTE" = native ]; then
    [ -e "$ENGINE/bin/wine" ] || mh_fail "the native engine's loader is not linked ($ENGINE/bin/wine): MetalHorizon repairs it before Play"
    [ -x "$ENGINE/bin/wine" ] || mh_fail "the native engine's signed loader is missing (WineLoader.app)"
fi
[ -x "$ENGINE/bin/wine" ] || mh_fail "Blackwell Engine is not installed ($ENGINE)"
[ -f "$ENGINE/lib/libgnutls.30.dylib" ] || mh_fail "this engine has no GnuTLS of its own ($ENGINE/lib)"
[ -e "$SOURCE" ] || mh_fail "the game folder is not there any more: $SOURCE (moved, renamed, or the drive is not connected)"
[ -d "$SOURCE" ] && [ ! -L "$SOURCE" ] || mh_fail "the game folder must be a real folder, not a link: $SOURCE"
if [ -L "$SOURCE/forzahorizon6.exe" ] && [ ! -e "$SOURCE/forzahorizon6.exe" ]; then
    mh_fail "forzahorizon6.exe in $SOURCE is a link to $(readlink "$SOURCE/forzahorizon6.exe"), which is gone: choose the folder the game is really in"
fi
[ -e "$SOURCE/forzahorizon6.exe" ] || mh_fail "no forzahorizon6.exe in $SOURCE: choose the folder that holds Forza Horizon 6"

PREFIX="$SOURCE/.metalhorizon-wine"
[ "$ROUTE" = native ] && PREFIX="$SOURCE/.metalhorizon-native"
PREFIX="${MH_PREFIX:-$PREFIX}"

if [ "$ROUTE" = native ]; then
    mh_native_engine_env
    export WINEPREFIX="$PREFIX"
    mh_native_game_env
else
    mh_engine_env
    export WINEPREFIX="$PREFIX"
    mh_game_env
fi
export MH_ROUTE="$ROUTE"

if [ -n "${MH_DRY_RUN:-}" ]; then
    export -p | sed -n 's/^declare -x //p' | grep -E '^(CX_|WINE|D3DM_|MTL_|HB_|DYLD_|MVK_|VKD3D_|DXVK_|VK_|FEX_|MESA_|GST_|MH_ROUTE)' | sort
    echo "run: $ENGINE/bin/wine forzahorizon6.exe"
    echo "cwd: $SOURCE"
    exit 0
fi

echo "== MetalHorizon Play, local Forza Horizon 6, $(date '+%Y-%m-%d %H:%M:%S')$([ "$ROUTE" = native ] && echo ', native Apple silicon engine')"
echo "  engine: $("$ENGINE/bin/wine" --version 2>/dev/null) ($(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$ENGINE/metalhorizon.json" 2>/dev/null | head -1))"
if [ "$ROUTE" = native ]; then
    echo "  renderer: vkd3d-proton on KosmicKrisp (Metal 4), FEX for x86-64 ($(cat "$MH_NATIVE/VERSION" 2>/dev/null || echo '?'))"
else
    echo "  D3DMetal: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$D3DM/external/D3DMetal.framework/Versions/A/Resources/Info.plist" 2>/dev/null)"
fi
echo "  macOS $(sw_vers -productVersion), $(sysctl -n machdep.cpu.brand_string), $(( $(sysctl -n hw.memsize) / 1073741824 )) GB"
echo "  game: $SOURCE"
mh_print_env

"$ENGINE/bin/wineserver" -k 2>/dev/null || true
mkdir -p "$PREFIX/drive_c/highball/logs" "$LOGS" "$(dirname "$GAME_LOG")" 2>/dev/null
: > "$GAME_LOG"
if [ ! -f "$PREFIX/system.reg" ]; then
    echo "== first start: setting up the Wine prefix (about a minute)$([ "$ROUTE" = native ] && echo '; the game then spends about 10 minutes on Optimizing for your PC')"
    "$ENGINE/bin/wine" wineboot -i >> "$GAME_LOG" 2>&1 || echo "WARN: wineboot did not finish cleanly"
    "$ENGINE/bin/wineserver" -w 2>/dev/null || true
fi
mh_crash_to_log
[ "$ROUTE" = native ] && mh_native_first_settings
cd "$SOURCE" || exit 1
echo "== game started. Close its window or quit from its own menu."
mh_run_game "$GAME_LOG" "$ENGINE/bin/wine" forzahorizon6.exe
CODE=$?
"$ENGINE/bin/wineserver" -w 2>/dev/null || true
echo "== game closed (exit $CODE)"
mh_tail_errors "$GAME_LOG"
exit "$CODE"
