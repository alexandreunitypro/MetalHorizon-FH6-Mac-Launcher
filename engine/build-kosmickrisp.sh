#!/bin/bash
# KosmicKrisp with MetalHorizon's patches (engine/patches-kosmickrisp), on the engine's own base: Mesa ce576c2 +
# Highball's hb-tree/kosmickrisp-arm64 (steamac/ then highball/). Local test builds only (2026-11-27).
#   bash engine/build-kosmickrisp.sh <work folder> <output folder>
# Needs Homebrew's llvm, libclc, spirv-llvm-translator and spirv-tools, Python >= 3.10 with meson and mako.
set -euo pipefail
W="${1:?work folder}"; OUT="${2:?output folder}"
HB="${HB_TREE:-$HOME/BlackwellEngine-build/arm64/hb-tree}/kosmickrisp-arm64"
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$W" "$OUT"
if [ ! -d "$W/mesa/.git" ]; then
    git init -q "$W/mesa"
    git -C "$W/mesa" fetch --depth 1 https://gitlab.freedesktop.org/mesa/mesa.git ce576c29ed90822ea15564e1e60cb48e455881bb
    git -C "$W/mesa" checkout -q FETCH_HEAD
    for p in "$HB"/steamac/*.patch "$HB"/highball/*.patch "$HERE"/patches-kosmickrisp/*.patch; do git -C "$W/mesa" apply "$p"; done
fi
[ -x "$W/venv/bin/meson" ] || { /opt/homebrew/bin/python3 -m venv "$W/venv"; "$W/venv/bin/pip" install -q meson mako packaging pyyaml; }
export PATH="$W/venv/bin:/opt/homebrew/opt/llvm/bin:$PATH" PKG_CONFIG_PATH=/opt/homebrew/opt/llvm/lib/pkgconfig:/opt/homebrew/lib/pkgconfig
[ -d "$W/build" ] || (cd "$W/mesa" && meson setup "$W/build" -Dbuildtype=release -Dvulkan-drivers=kosmickrisp -Dgallium-drivers= \
    -Dplatforms=macos -Dglx=disabled -Degl=disabled -Dgles1=disabled -Dgles2=disabled -Dopengl=false -Dllvm=enabled \
    -Dshared-llvm=enabled -Dzstd=disabled -Dvalgrind=disabled -Dlibunwind=disabled -Dbuild-tests=false)
ninja -C "$W/build"
# the driver beside its SPIRV-Tools, which Homebrew builds as a library of its own
cp "$W/build/src/kosmickrisp/vulkan/libvulkan_kosmickrisp.dylib" /opt/homebrew/opt/spirv-tools/lib/libSPIRV-Tools.dylib "$OUT/"
chmod u+w "$OUT"/*.dylib
install_name_tool -change /opt/homebrew/opt/spirv-tools/lib/libSPIRV-Tools.dylib @loader_path/libSPIRV-Tools.dylib "$OUT/libvulkan_kosmickrisp.dylib"
install_name_tool -id @rpath/libSPIRV-Tools.dylib "$OUT/libSPIRV-Tools.dylib"
codesign -s - -f "$OUT"/*.dylib
echo '{"file_format_version": "1.0.1", "ICD": {"library_path": "./libvulkan_kosmickrisp.dylib", "api_version": "1.4.305"}}' > "$OUT/kosmickrisp_icd.json"
