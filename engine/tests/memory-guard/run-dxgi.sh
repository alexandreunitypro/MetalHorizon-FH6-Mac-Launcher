#!/bin/bash
# rundxgi.sh <log>: dxgitest.exe with the native route's environment from metalhorizon-common.sh, on the cloned engine
cd "$(dirname "$0")"
mh_fail() { echo "FAIL $*"; exit 1; }
source "$HOME/FORZA-LAUNCHER-FOR-MAC-BLACKWELL-PROJECT/app/Resources/metalhorizon-common.sh"
MH_NATIVE=$PWD/native PREFIX=$PWD/prefix
export WINEPREFIX=$PREFIX
mh_native_engine_env
export MH_VK_LAYERS=$PWD/layer   # engine/layers/memory-budget/build.sh layer
mh_native_game_env
export WINEDEBUG=err+all
echo "DXVK_CONFIG=$DXVK_CONFIG"
"$ENGINE/bin/wine" dxgitest.exe > "$1" 2>&1
