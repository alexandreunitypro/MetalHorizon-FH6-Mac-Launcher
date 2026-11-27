#!/bin/bash
# runq.sh <log> [driver folder]: qtest.exe with the native route's environment (and another KosmicKrisp if given)
cd "$(dirname "$0")"
mh_fail() { echo "FAIL $*"; exit 1; }
source "$HOME/FORZA-LAUNCHER-FOR-MAC-BLACKWELL-PROJECT/app/Resources/metalhorizon-common.sh"
MH_NATIVE=$PWD/native PREFIX=$PWD/prefix GAME_LOG=$PWD/q-game.log
export WINEPREFIX=$PREFIX MH_VK_LAYERS=$PWD/layer
mh_native_engine_env
mh_native_game_env > /dev/null
unset WINE_PARALLEL_READS WINE_PARALLEL_READS_LOG MH_VK_STATS
[ -n "$2" ] && export VK_DRIVER_FILES="$2/kosmickrisp_icd.json"
export WINEDEBUG=err+all
"$ENGINE/bin/wine" qtest.exe > "$1" 2>&1
