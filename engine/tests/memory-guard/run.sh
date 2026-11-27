#!/bin/zsh
# run.sh <exe> <log>: runs the test under the cloned native engine and samples wired memory every 2 s
cd "${0:A:h}"
export WINEPREFIX=$PWD/prefix DYLD_FALLBACK_LIBRARY_PATH=$PWD/native/frameworks
export WINE_WIRE_BUDGET_MB=2048 WINE_WIRE_PROCESS=$1
( while true; do echo "$(date +%T) wired $(( $(vm_stat | awk '/wired down/ {gsub("\\.","",$4); print $4}') * 16384 / 1048576 )) MB"; sleep 2; done ) > $2.wired &
sampler=$!
native/engine/bin/wine $1 > $2 2>&1
kill $sampler
