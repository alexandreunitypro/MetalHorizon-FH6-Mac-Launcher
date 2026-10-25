#!/bin/bash
# MetalHorizon's Play button: starts Forza Horizon 6 exactly as tools/jouer.sh does (tools/mac_launch_fh6.sh with
# FH6_QUICK=1 FH6_CX_GPTK=1 FH6_D3DM4=1): no log, no trace. Keep the two in step.
# The app passes the folders:
#   MH_ENGINE         the Wine engine (bin/wine; renderers/d3dmetal-tsshim-hb for Highball's DirectX 12 shim)
#   MH_D3DMETAL       Apple's D3DMetal 4 (D3DMetal.framework + libd3dshared.dylib), from the Game Porting Toolkit 4
#   MH_GAME           the game folder: a real folder (xodus resolves symlinks) with a short path
#   MH_XODUS_CLI, MH_XODUS_SERVICE   the xodus binaries bundled in the app
#   MH_HUD=0          Apple's Metal HUD off (on by default, as in jouer.sh)
#   MH_LOGS           folder for the xodus-service log (default ~/Library/Logs/MetalHorizon)
#   MH_DRY_RUN=1      print the environment and the command, start nothing
set -u
ENGINE="${MH_ENGINE:?}"; GPTK="${MH_D3DMETAL:?}"; SOURCE="${MH_GAME:?}"
XCLI="${MH_XODUS_CLI:?}"; XSERVICE="${MH_XODUS_SERVICE:?}"
CX="/Applications/CrossOver.app/Contents/SharedSupport/CrossOver"
LOGS="${MH_LOGS:-$HOME/Library/Logs/MetalHorizon}"
fail() { echo "STOP: $1"; exit 1; }

[ -x "$ENGINE/bin/wine" ] || fail "no Wine engine in $ENGINE (bin/wine is missing)"
[ -f "$GPTK/libd3dshared.dylib" ] && [ -d "$GPTK/D3DMetal.framework" ] || fail "no D3DMetal 4 in $GPTK"
[ -d "$CX/lib64/apple_gptk/wine" ] || fail "CrossOver.app is needed for now (its d3d12 bridge and runtime libraries)"
[ -d "$SOURCE" ] && [ ! -L "$SOURCE" ] || fail "the game folder must be a real folder, not a link: $SOURCE"
[ -e "$SOURCE/forzahorizon6.exe" ] || fail "no forzahorizon6.exe in $SOURCE: download the game first"
PREFIX="$SOURCE/.blackwell-wine"                    # the prefix the working setup already has
[ -d "$PREFIX" ] || PREFIX="$SOURCE/.metalhorizon-wine"

export CX_ROOT="$ENGINE" CX_GRAPHICS_BACKEND=d3dmetal WINEPREFIX="$PREFIX" D3DM_MTL4=1
[ "${MH_HUD:-1}" != "0" ] && export MTL_HUD_ENABLED=1
# GPU reported to the game (Highball's recipe): D3DMetal says AMD by default and FH6 then crashes (FHE21).
export D3DM_VENDOR_ID=4318 D3DM_DEVICE_ID=10118 D3DM_DEVICE_DESCRIPTION="NVIDIA GeForce RTX 4070"
export WINEMSYNC=1
export WINEDLLOVERRIDES="concrt140,msvcp140,msvcp140_atomic_wait,vcruntime140,vcruntime140_1=n,b"
export XODUS_RUNTIME_DIR=/private/tmp/xodus-runtime-test
# CrossOver's d3d12 halves with Apple's D3DMetal 4.0 (shader model 6.8); the GPTK4 halves crash in D3D12CreateDevice.
export CX_APPLEGPTK_LIBD3DSHARED_PATH="$GPTK/libd3dshared.dylib"
export DYLD_LIBRARY_PATH="$ENGINE/lib:$CX/lib64:$GPTK" DYLD_FRAMEWORK_PATH="$GPTK"
HBSHIM="$ENGINE/renderers/d3dmetal-tsshim-hb/wine"
if [ -f "$HBSHIM/x86_64-windows/d3d12.dll" ]; then
    # Highball's shim in front of CrossOver's d3d12 clears FH205/FH206; the shader fixes go with it.
    export WINEDLLPATH_PREPEND="$HBSHIM:$CX/lib64/apple_gptk/wine" HB_D3D12_REAL="Z:$HBSHIM/x86_64-windows/apd12.dll"
    [ -d "$PREFIX/drive_c/highball/replace/fix" ] && export HB_TSSHIM_REPLACE=fix
else
    export WINEDLLPATH_PREPEND="$CX/lib64/apple_gptk/wine"
    echo "note: this engine has no Highball shim: the game will report FH205/FH206"
fi
export WINEDEBUG=-all

if [ -n "${MH_DRY_RUN:-}" ]; then
    # bash's own list: /usr/bin/env is protected by SIP and would not show the DYLD_ variables
    export -p | sed -n 's/^declare -x //p' | grep -E '^(CX_|WINE|D3DM_|MTL_|HB_|XODUS_|DYLD_)' | sort
    echo "run: $XCLI run $SOURCE $ENGINE/bin/wine --exe forzahorizon6.exe"
    exit 0
fi

pkill -f xodus-cli 2>/dev/null; sleep 1            # left over from an earlier launch
mkdir -p "$PREFIX/drive_c/highball/logs" "$LOGS" 2>/dev/null
# xodus-service holds the Microsoft account and answers the game's Xbox token requests; without it the game
# says "Cloud save synchronization failed". `xodus-cli run` does not start it.
RT="$XODUS_RUNTIME_DIR"
if [ -S "$RT/xodus.sock" ] && pgrep -qf xodus-service; then
    echo "xodus-service already running"
else
    mkdir -p "$RT" && chmod 700 "$RT"; rm -f "$RT/xodus.sock"
    echo "starting xodus-service (if macOS asks to use the 'Xodus Service' Keychain item, choose Always Allow)"
    ( cd /tmp && XODUS_RUNTIME_DIR="$RT" XODUS_LOG=info nohup "$XSERVICE" > "$LOGS/xodus-service.log" 2>&1 & )
    for _ in $(seq 60); do [ -S "$RT/xodus.sock" ] && break; sleep 1; done
    [ -S "$RT/xodus.sock" ] || echo "WARN: xodus-service did not start; no Xbox sign-in"
fi
"$ENGINE/bin/wineserver" -k 2>/dev/null || true
cd "$SOURCE" || exit 1
echo "== game started. Quit it from its menu, then wait about 30 s (the cloud save uploads)."
"$XCLI" run "$SOURCE" "$ENGINE/bin/wine" --exe forzahorizon6.exe >/dev/null 2>&1
"$ENGINE/bin/wineserver" -k 2>/dev/null || true
echo "== game closed"
