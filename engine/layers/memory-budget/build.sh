#!/bin/bash
# Builds the memory budget layer (arm64 macOS dylib) next to its manifest: build.sh <output folder>
set -e
cd "$(dirname "$0")"
out="${1:?output folder}"
mkdir -p "$out"
clang -arch arm64 -mmacosx-version-min=26.0 -O2 -Wall -fvisibility=hidden -dynamiclib -I/opt/homebrew/include \
    -install_name @rpath/libVkLayer_metalhorizon_memory_budget.dylib \
    -o "$out/libVkLayer_metalhorizon_memory_budget.dylib" budget_layer.c
cp VkLayer_metalhorizon_memory_budget.json "$out/"
codesign -s - -f "$out/libVkLayer_metalhorizon_memory_budget.dylib"
