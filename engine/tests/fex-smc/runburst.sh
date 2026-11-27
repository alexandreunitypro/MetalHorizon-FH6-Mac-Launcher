#!/bin/bash
# runfex.sh <log>: smcstall.exe under the cloned native engine with the route's FEX switches (and any FEX_* given)
cd "$(dirname "$0")"
mh_fail() { echo "FAIL $*"; exit 1; }
source "$HOME/FORZA-LAUNCHER-FOR-MAC-BLACKWELL-PROJECT/app/Resources/metalhorizon-common.sh"
W=$PWD/../wire; MH_NATIVE=$W/native PREFIX=$W/prefix GAME_LOG=$PWD/g.log
export WINEPREFIX=$PREFIX
mh_native_engine_env
mh_native_game_env > /dev/null
unset WINE_PARALLEL_READS WINE_PARALLEL_READS_LOG MH_VK_STATS VK_INSTANCE_LAYERS
[ -n "${EXTRA_UNSET:-}" ] && unset ${EXTRA_UNSET}
export WINEDEBUG=err+all; "$ENGINE/bin/wine" smcburst.exe ${BURST_ARGS:-} > "$1" 2>&1
