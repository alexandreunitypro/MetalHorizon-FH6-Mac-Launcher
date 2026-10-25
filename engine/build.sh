#!/bin/bash
# Build the MetalHorizon Wine engine from the pinned sources (engine/inputs.json) and the patch series
# (engine/series) into metalhorizon-engine-<date>-<commit>.tar.xz. Everything happens inside the work
# folder: the engine the game runs on today is not touched.
#   bash engine/build.sh [--source-only] [--tarball <crossover-sources-26.3.0.tar.gz>] [work folder]
# Work folder: ~/MetalHorizon-build by default. --source-only stops once the patches are applied
# (engine/verify-series.sh uses it). Files already in <work>/downloads are reused when their SHA-256 matches.
# Needs: an Apple silicon Mac with Rosetta (the engine is x86_64 and is built under `arch -x86_64`),
# Xcode Command Line Tools, Python 3, bison 3 and the GnuTLS headers (brew install bison gnutls).
# At run time, like the working engine: x86_64 libfreetype, libgnutls and libMoltenVK are dlopened from
# CrossOver.app's lib64 (DYLD_LIBRARY_PATH in tools/mac_launch_fh6.sh) until the engine bundles its own.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
ENG="$REPO/engine"
SOURCE_ONLY=0; TARBALL=""
while [ $# -gt 0 ]; do
    case "$1" in
        --source-only) SOURCE_ONLY=1 ;;
        --tarball) TARBALL="$2"; shift ;;
        -*) echo "unknown option $1"; exit 2 ;;
        *) break ;;
    esac
    shift
done
W="${1:-$HOME/MetalHorizon-build}"
mkdir -p "$W/downloads"

json() {  # json <key.path>: a value of engine/inputs.json (lists come out space-separated)
    python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
for k in sys.argv[2].split("."): d = d[k]
print(" ".join(d) if isinstance(d, list) else d)' "$ENG/inputs.json" "$1"
}
fetch() {  # fetch <inputs key> <file>: download unless already there, then check the SHA-256
    local url sha
    url="$(json "$1.url")"; sha="$(json "$1.sha256")"
    if [ ! -f "$2" ]; then
        echo "  download $url"
        curl -fL --retry 3 -o "$2.part" "$url" && mv "$2.part" "$2"
    fi
    [ "$(shasum -a 256 "$2" | cut -d' ' -f1)" = "$sha" ] || { echo "STOP: wrong SHA-256 for $2"; exit 1; }
}

echo "== 1. sources"
SRC_TGZ="${TARBALL:-$W/downloads/$(basename "$(json wine.url)")}"
fetch wine "$SRC_TGZ"
rm -rf "$W/src"; mkdir -p "$W/src"
tar -xzf "$SRC_TGZ" -C "$W/src" "$(json wine.subdir)"
SRC="$W/src/$(json wine.subdir)"

echo "== 2. patch series"
while IFS= read -r p; do
    case "$p" in ''|'#'*) continue ;; esac
    echo "  $p"
    patch -p1 -d "$SRC" --forward --batch --quiet < "$ENG/patches/$p" \
        || { echo "STOP: $p does not apply"; exit 1; }
done < "$ENG/series"
find "$SRC" -name '*.orig' -delete
SERIES_SHA="$(cd "$ENG" && cat series patches/*.patch | shasum -a 256 | cut -d' ' -f1)"
echo "  series fingerprint $SERIES_SHA"
if [ "$SOURCE_ONLY" = 1 ]; then echo "patched sources: $SRC"; exit 0; fi

echo "== 3. toolchain"
LM_TXZ="$W/downloads/$(basename "$(json llvm-mingw.url)")"
fetch llvm-mingw "$LM_TXZ"
LM="$W/toolchains/$(basename "$LM_TXZ" .tar.xz)"
[ -x "$LM/bin/x86_64-w64-mingw32-clang" ] || { mkdir -p "$W/toolchains"; tar -xJf "$LM_TXZ" -C "$W/toolchains"; }
BISON_DIR=/opt/homebrew/opt/bison/bin
[ -x "$BISON_DIR/bison" ] || BISON_DIR="$(dirname "$(command -v bison)")"
"$BISON_DIR/bison" --version | head -1 | grep -q ' 3\.' || { echo "STOP: bison 3 needed (brew install bison)"; exit 1; }
FT_TXZ="$W/downloads/$(basename "$(json freetype.url)")"
fetch freetype "$FT_TXZ"
tar -xJf "$FT_TXZ" -C "$W/src" "$(basename "$FT_TXZ" .tar.xz)/include"
FT_INC="$W/src/$(basename "$FT_TXZ" .tar.xz)/include"
GT_INC="$(brew --prefix gnutls 2>/dev/null)/include"
[ -f "$GT_INC/gnutls/gnutls.h" ] || { echo "STOP: GnuTLS headers needed (brew install gnutls)"; exit 1; }
export PATH="$LM/bin:$BISON_DIR:$PATH"
echo "  llvm-mingw $LM, bison $BISON_DIR, FreeType headers $FT_INC, GnuTLS headers $GT_INC"

echo "== 4. configure (x86_64, under Rosetta; log $W/configure.log)"
rm -rf "$W/build" "$W/out"; mkdir -p "$W/build"
# shellcheck disable=SC2046  # the flags are meant to split
( cd "$W/build" && arch -x86_64 "$SRC/configure" --prefix="$W/out/engine" $(json configure) \
    x86_64_CC=x86_64-w64-mingw32-clang ) > "$W/configure.log" 2>&1 \
    || { tail -30 "$W/configure.log"; echo "STOP: configure failed"; exit 1; }

echo "== 5. FreeType, GnuTLS and MoltenVK in config.h, as in the working engine"
# Wine dlopens these libraries by name at run time, so it only needs their headers to build. These are
# the defines tools/mac_enable_freetype.sh and tools/mac_enable_gnutls.sh wrote into the working engine.
python3 -I - "$W/build/include/config.h" "$W/build/Makefile" "$FT_INC" "$GT_INC" <<'PY'
import os, re, sys
cfg, mk, ft, gt = sys.argv[1:5]
c = open(cfg).read()
def define(name, value):
    global c
    if "#define %s " % name in c:
        return
    pat = "/* #undef %s */" % name
    if pat not in c:
        sys.exit("config.h has no %s" % name)
    c = c.replace(pat, "#define %s %s" % (name, value))
    print("  #define %s %s" % (name, value))
define("HAVE_FT2BUILD_H", "1")
define("SONAME_LIBFREETYPE", '"libfreetype.6.dylib"')
for full, part in re.findall(r"/\* #undef (HAVE_FREETYPE_(\w+)_H) \*/", c):
    if os.path.exists(os.path.join(ft, "freetype", part.lower() + ".h")):
        define(full, "1")
define("SONAME_LIBGNUTLS", '"libgnutls.30.dylib"')
define("HAVE_GNUTLS_CIPHER_INIT", "1")
define("SONAME_LIBMOLTENVK", '"libMoltenVK.dylib"')
define("SONAME_LIBVULKAN", '"libMoltenVK.dylib"')
open(cfg, "w").write(c)
t = open(mk).read()
for var, inc in (("FREETYPE_CFLAGS", ft), ("GNUTLS_CFLAGS", gt)):
    t, n = re.subn(r"(?m)^%s\s*=.*$" % var, "%s = -I%s" % (var, inc), t)
    if n != 1:
        sys.exit("Makefile: %s found %d times" % (var, n))
open(mk, "w").write(t)
PY

echo "== 6. build (log $W/make.log)"
( cd "$W/build" && arch -x86_64 make -j"$(sysctl -n hw.ncpu)" ) > "$W/make.log" 2>&1 \
    || { grep -n -m20 -E 'error:|Error [0-9]' "$W/make.log"; echo "STOP: build failed"; exit 1; }
( cd "$W/build" && arch -x86_64 make install-lib ) > "$W/install.log" 2>&1 \
    || { tail -20 "$W/install.log"; echo "STOP: install failed"; exit 1; }

echo "== 7. checks"
E="$W/out/engine"
fail() { echo "STOP: $1"; exit 1; }
[ -x "$E/bin/wine" ] || fail "no bin/wine"
[ -f "$E/lib/wine/x86_64-windows/xgameruntime.dll" ] || fail "no xgameruntime.dll"
strings -a "$E/lib/wine/x86_64-unix/win32u.so" | grep -q libfreetype.6.dylib || fail "win32u.so without FreeType"
strings -a "$E/lib/wine/x86_64-unix/bcrypt.so" | grep -q libgnutls.30.dylib || fail "bcrypt.so without GnuTLS"
if ! ls "$E/share/wine/fonts/"*.ttf >/dev/null 2>&1; then
    mkdir -p "$E/share/wine/fonts" && cp "$SRC/fonts/"*.ttf "$E/share/wine/fonts/"
    echo "  fonts copied from the source tree"
fi
echo "  $(arch -x86_64 "$E/bin/wine" --version), $(ls "$E/share/wine/fonts" | wc -l | tr -d ' ') fonts, $(du -sh "$E" | cut -f1)"

echo "== 8. package"
NAME="metalhorizon-engine-$(date -u +%Y%m%d)-$(git -C "$REPO" rev-parse --short HEAD)"
python3 -I - "$E/metalhorizon.json" "$ENG/inputs.json" "$SERIES_SHA" "$(git -C "$REPO" rev-parse HEAD)" <<'PY'
import json, sys, time
out, inputs, series, commit = sys.argv[1:5]
i = json.load(open(inputs))
json.dump({"built": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "commit": commit,
           "seriesSha256": series, "wineSha256": i["wine"]["sha256"],
           "llvmMingwSha256": i["llvm-mingw"]["sha256"],
           "runtimeLibraries": "libfreetype, libgnutls, libMoltenVK (x86_64) are not bundled yet"},
          open(out, "w"), indent=2)
PY
tar -C "$W/out" -cJf "$W/$NAME.tar.xz" engine
( cd "$W" && shasum -a 256 "$NAME.tar.xz" | tee "$NAME.tar.xz.sha256" )
echo "engine: $E"
echo "tarball: $W/$NAME.tar.xz"
