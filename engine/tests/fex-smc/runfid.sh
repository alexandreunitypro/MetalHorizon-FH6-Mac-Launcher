#!/bin/bash
# runfid.sh <outdir>: every 64-bit fidelity test under the scratch engine (route environment + any FEX/HB switches given)
cd "$(dirname "$0")"
mh_fail() { echo "FAIL $*"; exit 1; }
source "$HOME/FORZA-LAUNCHER-FOR-MAC-BLACKWELL-PROJECT/app/Resources/metalhorizon-common.sh"
W=$PWD/../wire; MH_NATIVE=$W/native PREFIX=$W/prefix GAME_LOG=$PWD/g.log
export WINEPREFIX=$PREFIX
mh_native_engine_env
mh_native_game_env > /dev/null
unset WINE_PARALLEL_READS WINE_PARALLEL_READS_LOG MH_VK_STATS VK_INSTANCE_LAYERS
mkdir -p "$1"
cd fid
for t in ctxtest cpuidtest x87test fibertest memtest tsctest syscalltest kattest drtest ordertest smcdata smcretire topdown regiontest cowtest imagequery imagemap; do
  [ -f $t.exe ] || continue
  timeout 300 "$ENGINE/bin/wine" $t.exe > "../$1/$t.log" 2>&1
  echo "$t exit $?" >> "../$1/exits.txt"
done
