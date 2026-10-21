#!/bin/bash
# Apply Highball's three Forza Wine patches (tools/forza-patches, GPL-3.0) to the CrossOver Wine
# source, then rebuild and install only the three affected DLLs, each with a .bak backup.
#   0017 -> kernelbase.dll (PE)   GetIntegratedDisplaySize stub (else FH6 aborts once its window opens)
#   0018 -> ntdll.so (unix)       commit charge = phys_footprint (else "87 GB / 32 GB" low-memory warning)
#   0019 -> advapi32.dll (PE)     keep the Xbox sign-in instead of a device code every launch
# Undo: tools/mac_apply_forza_patches.sh --undo
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${WORK:-/Users/alexandre/Documents/Codex/2026-10-19/goal-reprend-son-travail-on-invente/work}"
SRC="$WORK/crossover-source/sources/wine"
ENGINE="$WORK/crossover-source/out-x64/engine"
BUILD="$WORK/crossover-source/build-x64-cross"
mkdir -p "$REPO/out"; exec > >(tee "$REPO/out/forza-patches.log") 2>&1

F_SPEC="$SRC/dlls/kernelbase/kernelbase.spec"; F_MAIN="$SRC/dlls/kernelbase/main.c"
F_PROC="$SRC/dlls/ntdll/unix/process.c";       F_CRED="$SRC/dlls/advapi32/cred.c"
I_KB="$ENGINE/lib/wine/x86_64-windows/kernelbase.dll"
I_NT="$ENGINE/lib/wine/x86_64-unix/ntdll.so"
I_AD="$ENGINE/lib/wine/x86_64-windows/advapi32.dll"

if [ "${1:-}" = "--undo" ]; then
    for f in "$F_SPEC" "$F_MAIN" "$F_PROC" "$F_CRED" "$I_KB" "$I_NT" "$I_AD"; do
        [ -f "$f.pre-forza.bak" ] && cp "$f.pre-forza.bak" "$f" && echo "restored $(basename "$f")"
    done
    exit 0
fi

echo "== CrossOver source version"
grep -m1 "CrossOver\|crossover" "$SRC/VERSION" 2>/dev/null || grep -rm1 "26\.3\|26\.2\|CROSSOVER" "$SRC/configure.ac" 2>/dev/null | head -1 || echo "(version string not found)"

echo "== backup sources and installed DLLs"
for f in "$F_SPEC" "$F_MAIN" "$F_PROC" "$F_CRED" "$I_KB" "$I_NT" "$I_AD"; do
    [ -f "$f" ] || { echo "STOP: missing $f"; exit 1; }
    [ -f "$f.pre-forza.bak" ] || cp "$f" "$f.pre-forza.bak"
done

echo "== apply patches (patch -p1 --forward, skips already-applied hunks)"
cd "$SRC" || exit 1
for p in "$REPO"/tools/forza-patches/00*.patch; do
    echo "-- $(basename "$p")"
    patch -p1 --forward --fuzz=3 < "$p" || echo "   (hunks may already be applied; continuing)"
done
grep -q "stdcall GetIntegratedDisplaySize" "$F_SPEC" || { echo "STOP: 0017 not in kernelbase.spec"; exit 1; }
grep -q "phys_footprint" "$F_PROC" || { echo "STOP: 0018 not in process.c"; exit 1; }
grep -q "ERROR_NOT_FOUND) ret = ERROR_SUCCESS" "$F_CRED" || { echo "STOP: 0019 not in cred.c"; exit 1; }

echo "== build tools"
export SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
if ! command -v x86_64-w64-mingw32-gcc >/dev/null; then
    CC=$(find "$WORK" /opt/homebrew /usr/local /opt -maxdepth 6 \( -name x86_64-w64-mingw32-gcc -o -name x86_64-w64-mingw32-clang \) \( -type f -o -type l \) 2>/dev/null | head -1)
    [ -n "$CC" ] || { echo "STOP: no mingw cross compiler"; exit 1; }
    mkdir -p "$REPO/out/cross-bin"; ln -sf "$CC" "$REPO/out/cross-bin/x86_64-w64-mingw32-gcc"
    export PATH="$REPO/out/cross-bin:$(dirname "$CC"):$PATH"; echo "using $CC"
fi

echo "== rebuild and install the three DLLs"
make -C "$BUILD" dlls/kernelbase/x86_64-windows/kernelbase.dll || { echo "STOP: kernelbase build failed"; exit 1; }
make -C "$BUILD" dlls/advapi32/x86_64-windows/advapi32.dll   || { echo "STOP: advapi32 build failed"; exit 1; }
make -C "$BUILD" dlls/ntdll/ntdll.so                          || { echo "STOP: ntdll build failed"; exit 1; }
cp "$BUILD/dlls/kernelbase/x86_64-windows/kernelbase.dll" "$I_KB"
cp "$BUILD/dlls/advapi32/x86_64-windows/advapi32.dll"     "$I_AD"
cp "$BUILD/dlls/ntdll/ntdll.so"                           "$I_NT"
echo "== done"
for f in "$I_KB" "$I_AD" "$I_NT"; do shasum -a 256 "$f" | cut -c1-20,65-; done
