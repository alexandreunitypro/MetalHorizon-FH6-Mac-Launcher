#!/bin/bash
# Fix for the "Cloud save synchronization failed" box (found with tools/httpprobe).
# Cause: WinHttpQueryHeaders(WINHTTP_QUERY_RAW_HEADERS_CRLF, buffer=NULL) -- the "how big?" call that libHttpClient
# (PlayFab, Xbox services) makes first -- fails with GetLastError() == 0 on this Wine. Windows says
# ERROR_INSUFFICIENT_BUFFER (122) and puts the needed size in *buflen. libHttpClient treats anything but 122 as a
# hard error, drops the HTTP call at HEADERS_AVAILABLE and returns E_FAIL (0x80004005): the PlayFab login never
# completes, the save SDK reports 0x80004005, and the game shows the Game Saves box (even for "offline" mode).
# What this does, in order, stopping at the first problem:
#   1. back up dlls/winhttp/request.c, the engine's winhttp.dll and the prefix's winhttp.dll
#   2. in WinHttpQueryHeaders: remember the caller's buffer size; after query_headers() fails, if the needed size grew
#      past it and no error was set, set ERROR_INSUFFICIENT_BUFFER (what Windows does)
#   3. rebuild winhttp.dll, install it in the engine AND in the prefix (the game loads the prefix copy)
#   4. run tools/httpprobe and print the verdict (wanted: err=122 on every "size query" line)
# If request.c does not look as expected nothing is changed and the function is copied to the clipboard.
# Undo: tools/mac_fix_winhttp_headers.sh --undo
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${WORK:-/Users/alexandre/Documents/Codex/2026-10-19/goal-reprend-son-travail-on-invente/work}"
SRC="$WORK/crossover-source/sources/wine"
BUILD="$WORK/crossover-source/build-x64-cross"
ENGINE="$WORK/crossover-source/out-x64/engine"
PFX="${FH6_PREFIX:-$HOME/FH6/.blackwell-wine}"
F="$SRC/dlls/winhttp/request.c"
EDLL="$ENGINE/lib/wine/x86_64-windows/winhttp.dll"
PDLL="$PFX/drive_c/windows/system32/winhttp.dll"
CXLIB="/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/lib64"
mkdir -p "$REPO/out"; exec > >(tee "$REPO/out/fix-winhttp.log") 2>&1

if [ "${1:-}" = "--undo" ]; then
    for f in "$F" "$EDLL" "$PDLL"; do [ -f "$f.pre-qh.bak" ] && cp "$f.pre-qh.bak" "$f" && echo "restored $(basename "$f") ($f)"; done
    exit 0
fi

[ -f "$F" ] || { echo "STOP: $F not found"; exit 1; }

echo "== backups"
for f in "$F" "$EDLL" "$PDLL"; do
    [ -f "$f" ] && { [ -f "$f.pre-qh.bak" ] || cp "$f" "$f.pre-qh.bak"; echo "saved $f"; }
done

echo "== edit WinHttpQueryHeaders"
python3 - "$F" "$REPO/out/winhttp-querydump.txt" <<'PY'
import re, sys
path, dump = sys.argv[1:3]
s = open(path).read()
if "ERROR_INSUFFICIENT_BUFFER (122)" in s:
    print("already patched in the source"); sys.exit(0)
lines = s.split("\n")
start = next((i for i, l in enumerate(lines) if re.match(r"BOOL WINAPI WinHttpQueryHeaders\s*\(", l)), None)
def fail(msg):
    print("STOP:", msg)
    if start is not None:
        end = next((i for i in range(start, len(lines)) if lines[i] == "}"), start + 60)
        open(dump, "w").write("\n".join(lines[start:end + 1]))
        print("the function text was written to", dump)
    sys.exit(3)
if start is None: fail("WinHttpQueryHeaders not found")
brace = next((i for i in range(start, start + 6) if lines[i] == "{"), None)
if brace is None: fail("opening brace not found")
end = next((i for i in range(brace, len(lines)) if lines[i] == "}"), None)
if end is None: fail("end of function not found")
call = next((i for i in range(brace, end) if re.search(r"\b\w+\s*=\s*query_headers\s*\(", lines[i])), None)
if call is None: fail("call to query_headers not found")
var = re.search(r"\b(\w+)\s*=\s*query_headers\s*\(", lines[call]).group(1)
ret = next((i for i in range(end, call, -1) if re.match(r"\s*return\s+%s\s*;" % re.escape(var), lines[i])), None)
if ret is None: fail("final 'return %s;' not found" % var)
if "buflen" not in "\n".join(lines[start:brace]): fail("parameter 'buflen' not found in the prototype")
fix = [
    "    /* Windows reports ERROR_INSUFFICIENT_BUFFER (122) when the buffer was too small (or NULL) and puts the needed",
    "     * size in *buflen; callers such as libHttpClient test for exactly that and fail the request otherwise. */",
    "    if (!%s && buflen && *buflen > in_len && GetLastError() == ERROR_SUCCESS) SetLastError( ERROR_INSUFFICIENT_BUFFER );" % var,
]
lines[ret:ret] = fix                       # later line first, so the earlier index stays valid
lines[brace + 1:brace + 1] = ["    DWORD in_len = buflen ? *buflen : 0;"]
open(path, "w").write("\n".join(lines))
print("patched: variable '%s', function lines %d-%d" % (var, start + 1, end + 2))
PY
rc=$?
if [ $rc -eq 3 ]; then
    [ -f "$REPO/out/winhttp-querydump.txt" ] && pbcopy < "$REPO/out/winhttp-querydump.txt" && echo "== TEXTE COPIE : colle-le dans le chat (Cmd+V)"
    exit 1
fi
[ $rc -eq 0 ] || { echo "STOP: edit failed"; exit 1; }
grep -n -B1 -A1 "ERROR_INSUFFICIENT_BUFFER (122)" "$F" | cut -c1-170

echo "== build tools"
export SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
if ! command -v x86_64-w64-mingw32-gcc >/dev/null; then
    CC=$(find "$WORK" /opt/homebrew /usr/local /opt -maxdepth 6 \( -name x86_64-w64-mingw32-gcc -o -name x86_64-w64-mingw32-clang \) \( -type f -o -type l \) 2>/dev/null | head -1)
    [ -n "$CC" ] || { echo "STOP: no mingw cross compiler"; exit 1; }
    mkdir -p "$REPO/out/cross-bin"; ln -sf "$CC" "$REPO/out/cross-bin/x86_64-w64-mingw32-gcc"
    export PATH="$REPO/out/cross-bin:$(dirname "$CC"):$PATH"; echo "using $CC"
fi
echo "== build winhttp.dll"
touch "$F"
make -C "$BUILD" dlls/winhttp/x86_64-windows/winhttp.dll > "$REPO/out/fix-winhttp-make.log" 2>&1 \
    || { echo "STOP: build failed"; grep -m6 -E "error|Error" "$REPO/out/fix-winhttp-make.log"; echo "restoring the source"; cp "$F.pre-qh.bak" "$F"; exit 1; }
BUILT="$BUILD/dlls/winhttp/x86_64-windows/winhttp.dll"
[ -f "$BUILT" ] || BUILT="$(find "$BUILD/dlls/winhttp" -name winhttp.dll -path '*x86_64-windows*' | head -1)"
[ -n "$BUILT" ] && [ -f "$BUILT" ] || { echo "STOP: built winhttp.dll not found"; exit 1; }
tail -2 "$REPO/out/fix-winhttp-make.log" | cut -c1-160
if cmp -s "$BUILT" "$EDLL.pre-qh.bak" 2>/dev/null; then echo "STOP: the built DLL is identical to the old one (nothing was recompiled)"; exit 1; fi
cp "$BUILT" "$EDLL" && echo "installed $EDLL ($(stat -f %z "$EDLL") bytes)"
if [ -f "$PDLL" ]; then cp "$BUILT" "$PDLL" && echo "installed $PDLL"; else echo "note: no winhttp.dll in the prefix (the engine copy is used)"; fi

echo "== verdict: tools/httpprobe (no game, no credentials)"
export CX_ROOT="$ENGINE" WINEPREFIX="$PFX" WINEDEBUG="err+all" DYLD_LIBRARY_PATH="$ENGINE/lib:$CXLIB"
"$ENGINE/bin/wineserver" -k 2>/dev/null
"$ENGINE/bin/wine" "$REPO/tools/httpprobe/httpprobe.exe" > "$REPO/out/httpprobe.log" 2>/dev/null &
PID=$!
for i in $(seq 120); do kill -0 "$PID" 2>/dev/null || break; sleep 1; done
kill "$PID" 2>/dev/null
grep "size query\|RESULT\|SUMMARY" "$REPO/out/httpprobe.log" | cut -c1-170
"$ENGINE/bin/wineserver" -k 2>/dev/null
if grep -q "size query: ok=0 err=122" "$REPO/out/httpprobe.log" && ! grep -q "size query: ok=0 err=0 " "$REPO/out/httpprobe.log"; then
    echo "== VERDICT: CORRIGE (err=122 comme Windows)"
else
    echo "== VERDICT: PAS CORRIGE (voir les lignes ci-dessus)"
fi
cp "$REPO/out/fix-winhttp.log" "$REPO/out/fix-winhttp-report.txt"; grep "size query\|RESULT\|SUMMARY\|VERDICT\|installed\|patched\|STOP" "$REPO/out/fix-winhttp.log" > "$REPO/out/fix-winhttp-report.txt"
pbcopy < "$REPO/out/fix-winhttp-report.txt"
echo "== RAPPORT COPIE : colle-le dans le chat (Cmd+V)"
