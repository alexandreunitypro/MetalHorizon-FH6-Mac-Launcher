#!/bin/bash
# Build MetalHorizon.app and the files of a GitHub release.
#   bash app/build-app.sh [version, default 0.1.0]
# Output in app/dist/: MetalHorizon.app, MetalHorizon-<version>.zip, xodus-source-<version>.tar.gz, SHA256SUMS(.sig).
# XODUS_CLI / XODUS_SERVICE: the xodus binaries to bundle, and XODUS_CLI_SRC / XODUS_SERVICE_SRC the source trees
# they were built from (both GPL-3.0: the release carries that source). Defaults: the working setup's.
# UPDATE_KEY: an Ed25519 private key (PEM). The app then accepts only updates whose SHA256SUMS.sig it verifies.
# OPENSSL: an OpenSSL 3 (macOS's LibreSSL has no Ed25519). Default: Homebrew's.
# Nothing from Apple or CrossOver goes into the app: the user picks D3DMetal from Apple's Game Porting Toolkit.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:-2.4.3}"
WORK="${WORK:-/Users/alexandre/Documents/Codex/2026-10-19/goal-reprend-son-travail-on-invente/work}"
XODUS_CLI="${XODUS_CLI:-$WORK/xodus/target/release/xodus-cli}"
# The service is built from the Ferestre tree (its source below), with patches/xodus-cli/0003 (compact JWE tickets as
# t=): without it every Xbox user token request got 400 and the game said Initialization Failed (issues #1, #9, #13).
XODUS_SERVICE="${XODUS_SERVICE:-$WORK/xodus-ferestre/target/release/xodus-service}"
[ "$XODUS_SERVICE" -nt "$WORK/xodus-ferestre/crates/xodus/src/models/secrets.rs" ] || [ -n "${XODUS_SERVICE_ANY:-}" ] || { echo "STOP: xodus-service is older than its JWE fix: rebuild it (cargo build --release -p xodus-service)"; exit 1; }
XODUS_CLI_SRC="${XODUS_CLI_SRC:-$WORK/xodus}"
XODUS_SERVICE_SRC="${XODUS_SERVICE_SRC:-$WORK/xodus-ferestre}"   # see the header of patches/xodus-cli/0002
for f in "$XODUS_CLI" "$XODUS_SERVICE"; do [ -x "$f" ] || { echo "STOP: $f not found"; exit 1; }; done
UPDATE_KEY_PLIST=""
OPENSSL="${OPENSSL:-/opt/homebrew/opt/openssl/bin/openssl}"
if [ -n "${UPDATE_KEY:-}" ]; then
    [ -x "$OPENSSL" ] || { echo "STOP: $OPENSSL not found (brew install openssl)"; exit 1; }
    PUBLIC_KEY="$("$OPENSSL" pkey -in "$UPDATE_KEY" -pubout -outform DER | tail -c 32 | base64)"
    UPDATE_KEY_PLIST="<key>MHUpdatePublicKey</key><string>$PUBLIC_KEY</string>"
fi

echo "== build"
if [ -n "${MH_BINARY:-}" ]; then
    BIN="$MH_BINARY"
else
    swift build -c release --arch arm64
    BIN="$(swift build -c release --arch arm64 --show-bin-path)/MetalHorizon"
fi
[ -x "$BIN" ] || { echo "STOP: the compiled app binary is missing ($BIN)"; exit 1; }

echo "== bundle"
DIST="${MH_DIST:-$PWD/dist}"; APP="$DIST/MetalHorizon.app"; RES="$APP/Contents/Resources"
rm -rf "$DIST"; mkdir -p "$APP/Contents/MacOS" "$RES"
cp "$BIN" "$APP/Contents/MacOS/MetalHorizon"
for script in metalhorizon-common.sh metalhorizon-play.sh metalhorizon-steam.sh metalhorizon-custom.sh metalhorizon-tool.sh; do
    cp "Resources/$script" "$RES/"; chmod 755 "$RES/$script"
done
[ -f components.json ] || { echo "STOP: no app/components.json (bash app/update-components.sh)"; exit 1; }
cp components.json "$RES/components.json"
cp Resources/fh6-native-UserConfigSelections.xml "$RES/"   # the native route's first-start graphics settings
# Blackwell Memory Guard (test): the Vulkan layer that gives the native route a video memory budget sized to the Mac
bash ../engine/layers/memory-budget/build.sh "$RES/vulkan-layers"
cp -R Localization/*.lproj "$RES/"   # the screens in the Mac's language (Localization/generate.py)
# Where the players' reports go: the developer's Mac (tools/reports-receiver writes app/report-endpoint.json, kept out of
# git). Without it, the app keeps the feedback window and opens a GitHub issue for a problem report.
if [ -f report-endpoint.json ]; then
    python3 -I -c 'import json, sys; d = json.load(open(sys.argv[1])); assert d["kind"] == "metalhorizon" and d["url"].startswith("https://") and len(d["key"]) >= 32' \
        report-endpoint.json || { echo "STOP: app/report-endpoint.json is not a metalhorizon endpoint over https"; exit 1; }
    cp report-endpoint.json "$RES/report-endpoint.json"
    echo "== reports go to $(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["url"])' report-endpoint.json)"
else
    echo "== no app/report-endpoint.json: reports open a GitHub issue (tools/reports-receiver/README.md)"
fi
cp "$XODUS_CLI" "$RES/xodus-cli"; cp "$XODUS_SERVICE" "$RES/xodus-service"
chmod 755 "$RES/xodus-cli" "$RES/xodus-service"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>MetalHorizon</string>
    <key>CFBundleIdentifier</key><string>io.github.alexandreunitypro.metalhorizon</string>
    <key>CFBundleName</key><string>MetalHorizon X</string>
    <key>CFBundleDisplayName</key><string>MetalHorizon X</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    $UPDATE_KEY_PLIST
</dict>
</plist>
PLIST
cp icon/AppIcon.icns "$RES/AppIcon.icns"   # the app's icon (icon/make-icon.swift makes it from icon/AppIcon-source.jpg)
# Microsoft's sign-in page needs xodus-cli to run as an app of its own (it opens a web view).
LOGIN="$RES/Xodus Login.app"
mkdir -p "$LOGIN/Contents/MacOS"
cp "$XODUS_CLI" "$LOGIN/Contents/MacOS/xodus-login"
cat > "$LOGIN/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>xodus-login</string>
    <key>CFBundleIdentifier</key><string>org.xodus-gaming.xodus-cli</string>
    <key>CFBundleName</key><string>Xodus Login</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>0.1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

echo "== no Apple or CrossOver file in the app"
if find "$APP" \( -iname '*d3dmetal*' -o -iname 'libd3dshared*' -o -iname '*crossover*' -o -iname 'd3d12*' \) | grep .; then
    echo "STOP: the files above must not be shipped"; exit 1
fi

echo "== sign (ad hoc: not notarized yet)"
codesign --force --sign - "$LOGIN"
codesign --force --sign - "$RES/xodus-cli" "$RES/xodus-service"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

echo "== release files"
ditto -c -k --norsrc --keepParent "$APP" "$DIST/MetalHorizon-$VERSION.zip"
# GPL-3.0 corresponding source of the two bundled xodus binaries: the trees they were built from.
SRCSTAGE="$DIST/xodus-source-$VERSION"
mkdir -p "$SRCSTAGE"
rsync -a --exclude target --exclude .git --exclude '*.bak' --exclude '.DS_Store' "$XODUS_CLI_SRC/" "$SRCSTAGE/xodus-cli-source/"
rsync -a --exclude target --exclude .git --exclude '*.bak' --exclude '.DS_Store' "$XODUS_SERVICE_SRC/" "$SRCSTAGE/xodus-service-source/"
{
    echo "Source of the xodus binaries in MetalHorizon $VERSION (GPL-3.0, https://github.com/xodus-gaming/xodus)."
    echo "xodus-cli-source/: xodus $(git -C "$XODUS_CLI_SRC" rev-parse --short HEAD 2>/dev/null || echo '?') with local changes; build: cargo build --release -p xodus-cli"
    echo "xodus-service-source/: xodus with MetalHorizon's patches/xodus-cli/0002 to 0005 (title XSTS, compact JWE tickets, the account check, and the Store answers: licence tokens, the game's licence, the catalog bridge from Ferestre's icex/xodus, account roles); build: PROTOC=<protoc> cargo build --release -p xodus-service"
    echo "SHA-256 of the bundled binaries:"
    shasum -a 256 "$XODUS_CLI" "$XODUS_SERVICE" | sed 's|  .*/|  |'
} > "$SRCSTAGE/README.txt"
tar -C "$DIST" -czf "$DIST/xodus-source-$VERSION.tar.gz" "xodus-source-$VERSION"
rm -rf "$SRCSTAGE"
( cd "$DIST" && shasum -a 256 "MetalHorizon-$VERSION.zip" "xodus-source-$VERSION.tar.gz" | tee SHA256SUMS )
if [ -n "${UPDATE_KEY:-}" ]; then
    "$OPENSSL" pkeyutl -sign -inkey "$UPDATE_KEY" -rawin -in "$DIST/SHA256SUMS" | base64 > "$DIST/SHA256SUMS.sig"
fi
du -sh "$APP" "$DIST/MetalHorizon-$VERSION.zip" "$DIST/xodus-source-$VERSION.tar.gz"
