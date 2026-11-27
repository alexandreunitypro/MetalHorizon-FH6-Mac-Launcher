#!/bin/bash
# runread.sh <engine folder> <log> <readtest args after the file...>: readtest.exe on big.bin under that engine
cd "$(dirname "$0")"
E="$1"; LOG="$2"; shift 2
export WINE_PARALLEL_READS="${PAR:-}" WINE_PARALLEL_READS_LOG="${PARLOG:-}"
export WINEPREFIX=$PWD/../wire/prefix DYLD_FALLBACK_LIBRARY_PATH=$E/frameworks
"$E/engine/bin/wine" readtest.exe "Z:${PWD//\//\\}\\big.bin" "$@" >> "$LOG" 2>&1
