#!/bin/bash
# MetalHorizon and the Steam edition of Forza Horizon 6. One prefix holds Steam and the game, as on Windows: the
# game needs the Steam client running beside it in the same prefix (without it, Highball measured, it closes after
# about 12 s). It runs on Blackwell Engine Native, the one engine of every edition (Wine 11.18 for arm64, FEX for the
# game's x86-64 code and Steam's 32-bit client, vkd3d-proton and DXVK on KosmicKrisp): no hitch every second. Following
# Highball's recipe for its arm64 line (gauthierpiarrette/highball, SteamRestart.swift and WineRunner.swift;
# highball-db recipes/launchers/steam.json; highball-engine patches-arm64/README, 0035), measured on this engine:
#   - One environment for Steam and the game: the vkd3d-proton overlay carries DXVK's d3d11 and dxgi, which Steam's
#     browser draws its window with, and there is no msync on this engine, so client and game never differ in mode.
#   - Steam's browser (steamwebhelper.exe) cannot start its GPU process inside Chromium's sandbox under FEX: the
#     registry gives it --no-sandbox --disable-gpu-sandbox (engine patch 0035, AppDefaults CommandLineAppend). Its GPU
#     stays on: with --disable-gpu as well, its window stayed black (2026-11-28, M5 Pro, macOS 27.2).
#   - The game is launched by a silent client: `steam.exe -silent -applaunch <appid>`, and inherits its environment.
#   - Steam is stopped with its own -shutdown, never with wineserver -k, so it keeps its sign-in and its game.
#   - Background starts use a plain subshell, never nohup: /usr/bin/nohup is protected by SIP, which drops the DYLD
#     variables the engine needs.
#   - A game an earlier MetalHorizon installed in its Steam prefix (Rosetta engine) is cloned into this one at install
#     (APFS: instant, no extra space, the original untouched), so Steam does not download it again.
#
#   bash metalhorizon-steam.sh prefix|install|open|play|stop|status
# Variables (and the shared ones in metalhorizon-common.sh):
#   MH_NATIVE         Blackwell Engine Native (engine/, frameworks/, renderers/)
#   MH_PREFIX         the Steam prefix on the native engine (~/Library/Application Support/MetalHorizon/Steam Native)
#   MH_LEGACY_PREFIX  the earlier Steam prefix (Rosetta), read only: the game installed there is cloned at install
#   MH_STEAM_APPID    default 2483190, Forza Horizon 6
#   MH_LOGS, MH_GAME_LOG   where Steam's output goes (the game's output is Steam's: the game is its child)
#   MH_WAIT_MINUTES   how long play waits for the game to appear (default 30: Steam may update first)
set -u
. "$(dirname "$0")/metalhorizon-common.sh"
ACTION="${1:-status}"
NATIVE="${MH_NATIVE:?}"; ENGINE="$NATIVE/engine"; PREFIX="${MH_PREFIX:?}"; APPID="${MH_STEAM_APPID:-2483190}"
LEGACY="${MH_LEGACY_PREFIX:-}"
LOGS="${MH_LOGS:-$HOME/Library/Logs/MetalHorizon}"
GAME_LOG="${MH_GAME_LOG:-$LOGS/steam-client.log}"
STEAM_DIR="$PREFIX/drive_c/Program Files (x86)/Steam"
STEAM_EXE="$STEAM_DIR/steam.exe"
[ -f "$STEAM_EXE" ] || [ ! -f "$STEAM_DIR/Steam.exe" ] || STEAM_EXE="$STEAM_DIR/Steam.exe"   # case-sensitive volumes
STEAM_WIN='C:\Program Files (x86)\Steam\steam.exe'
# Steam's own log: what the client is doing with the launch ("LaunchApp waiting for user response to ShowInterstitials"),
# which its silent mode never prints. CONSOLE_FROM: where the current launch's lines start.
STEAM_CONSOLE="$STEAM_DIR/logs/console_log.txt"; CONSOLE_FROM=0; CONSOLE_INODE=""
console_mark() { CONSOLE_FROM=$(mh_size "$STEAM_CONSOLE"); CONSOLE_INODE=$(stat -f %i "$STEAM_CONSOLE" 2>/dev/null); }
# what Steam wrote to its console log since console_mark; all of it when Steam started a new file (it rotates its logs)
console_since() {
    if [ "$(stat -f %i "$STEAM_CONSOLE" 2>/dev/null)" != "$CONSOLE_INODE" ]; then cat "$STEAM_CONSOLE" 2>/dev/null
    else tail -c +"$((CONSOLE_FROM + 1))" "$STEAM_CONSOLE" 2>/dev/null; fi
}
SETUP="$HOME/Library/Application Support/MetalHorizon/Downloads/SteamSetup.exe"
# Valve's own hosts for the same installer. cdn.steampowered.com is not among them: on some networks it lands on a
# generic Akamai edge with the wrong certificate and the store's HTML (MetalHorizon issue, macOS 27.2, M4 Pro).
MIRRORS=(
    "https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe"
    "https://media.steampowered.com/client/installer/SteamSetup.exe"
    "https://cdn.cloudflare.steamstatic.com/client/installer/SteamSetup.exe"
    "https://cdn.fastly.steamstatic.com/client/installer/SteamSetup.exe"
)

[ -e "$ENGINE/bin/wine" ] || mh_fail "the native engine's loader is not linked ($ENGINE/bin/wine): MetalHorizon repairs it before Play"
[ -x "$ENGINE/bin/wine" ] || mh_fail "Blackwell Engine Native is not installed ($ENGINE)"
case "$ACTION" in status) ;; *)
    [ -f "$ENGINE/lib/wine/i386-windows/ntdll.dll" ] \
        || mh_fail "this engine has no 32-bit half, and Steam is a 32-bit program" ;;
esac
mh_native_engine_env
export WINEPREFIX="$PREFIX"
# Steam and the game share this environment (the game inherits the client's): the game's own stack, Highball's FH6
# route on this engine, for every process of the prefix.
case "$ACTION" in status|stop) ;; *) mh_native_game_env ;; esac
export MH_ROUTE=native
# no msync on the native engine: Steam's window and the game share one mode
GAME_SYNC=none
# Steam's browser under FEX: no sandbox for its GPU process, which then starts (written once per prefix)
STEAMWEBHELPER_ARGS='--no-sandbox --disable-gpu-sandbox'
steamwebhelper_switches() {
    [ -f "$PREFIX/user.reg" ] || return 0
    grep -q "\"CommandLineAppend\"=\"$STEAMWEBHELPER_ARGS\"" "$PREFIX/user.reg" 2>/dev/null && return 0
    "$ENGINE/bin/wine" reg add 'HKCU\Software\Wine\AppDefaults\steamwebhelper.exe' /v CommandLineAppend /t REG_SZ \
        /d "$STEAMWEBHELPER_ARGS" /f >> "$LOGS/steam-prefix.log" 2>&1 || echo "WARN: could not set Steam's browser switches"
}
# The Steam edition signs in to Xbox with the Gaming Runtime it ships in its own folder: "When building for Steam, you
# must include xgameruntime.dll in your game directory" (Microsoft's GDK since October 2025, PlayFab Game Saves,
# "October 2025 GDK changes"). That copy signs in with a code at microsoft.com/link the first time and keeps it in
# Windows' credential store. The engine's xgameruntime is the Xbox edition's, whose sign-in is xodus-service, and Wine
# prefers its builtin to the game's copy: up to 1.0.4 it took the sign-in over with no service behind it (E:0-0-L-8,
# issues #9, #13, #16, #17); off (=d) from 1.1.0 to 2.1.2, it took the game's own copy with it, and the game had no
# Xbox sign-in at all ("Sign In Required", issue #21). Native only: the game's own copy loads and the builtin never
# does, as in Highball's engine, which has no xgameruntime.
export WINEDLLOVERRIDES="xgameruntime=n${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}"
# As on a Windows PC and in Highball's engine, a Steam game has no package identity: Microsoft's Gaming Runtime then
# reads the MicrosoftGame.config beside it as an unpackaged game. 2.2.1 and 2.2.2 kept the identity the engine gives a
# program with that file beside it (engine patch 0002), the Microsoft Store copy's: the sign-in worked, then the game
# stopped with E:0-0-L-8 ("Initialization Failed", issue #21). Without it the runtime only starts on Blackwell Engine
# 1.4.1 and later (patch 0020; 1.4 gave E_GAMERUNTIME_GAMECONFIG_BAD_FORMAT). A manifest without <Identity> gives none
# to every program of this prefix; the file has to exist, or the engine looks beside the program again.
NO_IDENTITY="$PREFIX/drive_c/metalhorizon/no-package-identity.xml"
export WINE_PACKAGE_MANIFEST='C:\metalhorizon\no-package-identity.xml'
no_package_identity() {
    [ -d "$PREFIX/drive_c" ] || return 0
    grep -q '<MetalHorizon/>' "$NO_IDENTITY" 2>/dev/null && return 0
    mkdir -p "$(dirname "$NO_IDENTITY")" 2>/dev/null
    printf '%s\n' '<?xml version="1.0" encoding="utf-8"?>' \
        '<!-- MetalHorizon: no package identity for the programs of the Steam prefix, as on a Windows PC. -->' \
        '<MetalHorizon/>' > "$NO_IDENTITY" 2>/dev/null || echo "WARN: could not write $NO_IDENTITY"
}
no_package_identity
# wineboot copies every builtin DLL of the engine into the prefix's system folders, xgameruntime among them, where
# Windows without the Xbox app, Proton and Highball's engine have none: a game looking for a system Gaming Runtime would
# find one there that cannot load (native only, above). Set aside, and again during Play, since wineboot brings it back
# after an engine update (the client's first start).
runtime_copies_aside() {
    local f
    for f in "$PREFIX/drive_c/windows/system32/xgameruntime.dll" "$PREFIX/drive_c/windows/syswow64/xgameruntime.dll"; do
        [ -f "$f" ] && mv -f "$f" "$f.metalhorizon-aside" 2>/dev/null
    done
    return 0
}
runtime_copies_aside
# What the programs of this prefix get, as one number: raised when it changes, so that a Steam client started by an
# older MetalHorizon, whose environment the game would inherit, is restarted before it starts the game.
# 2: xgameruntime native only and no package identity (2.2.0). 3: native only, with the package identity (2.2.1).
# 4: the Xbox sign-in's requests in the game log (2.2.2). 5: no package identity again, on engine 1.4.1 (2.2.3).
# 6: the native engine, one environment for Steam and the game (2.4.0).
STEAM_ENV=6
# The Xbox sign-in (issue #21): the game's own Gaming Runtime talks to login.live.com and the Xbox services through
# WinHTTP. Each request's host and path and each answer's status (and Microsoft's X-WLID-Error) go to the game log, for
# Export Diagnostics; the rest of WinHTTP's trace, headers and bodies, is dropped here. No token is in what is kept.
SIGNIN_TRACE="${MH_WINEDEBUG:--all},trace+winhttp"
signin_filter() {
    awk '!/trace:winhttp:/ { print; fflush(); next }
         /WinHttpConnect .*L"|WinHttpOpenRequest .*L"/ { sub(/^[0-9a-f]+:trace:winhttp:/, "xbox-signin: "); print; fflush(); next }
         /read_reply version/ { sub(/^[0-9a-f]+:trace:winhttp:read_reply version \["HTTP\/1.1"\] /, "xbox-signin: answer "); print; fflush(); next }
         /X-WLID-Error: / { if (match($0, /X-WLID-Error: 0x[0-9A-Fa-f]+/)) { print "xbox-signin: " substr($0, RSTART, RLENGTH); fflush() } next }'
}
mkdir -p "$LOGS" 2>/dev/null

# --- processes of this prefix -------------------------------------------------------------------------------------
# A Wine process works in a folder of its prefix (drive_c/windows, the Steam folder, the game's folder): that is how
# it is told apart, as Highball's ProcessTable does. Its environment cannot be read: Wine writes the Windows command
# line over it. So the mode a client was started in (window or game, and the sync that goes with it) is written down
# when MetalHorizon starts it.
PREFIX_REAL="$(cd "$PREFIX" 2>/dev/null && pwd -P || echo "$PREFIX")"
MARKER="$PREFIX/.metalhorizon-steam-mode"
prefix_pids() {
    lsof -a -d cwd -u "$(id -u)" -Fpn 2>/dev/null | awk -v root="$PREFIX_REAL/" '
        /^p/ { pid = substr($0, 2) }
        /^n/ { if (index(substr($0, 2) "/", root) == 1) print pid }'
}
prefix_processes() {   # pid<TAB>command, for the Wine processes of this prefix
    local pid
    for pid in $(prefix_pids); do printf '%s\t%s\n' "$pid" "$(ps -ww -o command= -p "$pid" 2>/dev/null)"; done
}
client_pids() { prefix_processes | awk -F'\t' 'tolower($2) ~ /(^|[\\\/])steam\.exe/ {print $1}'; }
helper_pids() { prefix_processes | awk -F'\t' 'tolower($2) ~ /(steam\.exe|steamwebhelper|steamservice|steamerrorreporter|gameoverlayui)/ {print $1}'; }
game_pids() { prefix_processes | awk -F'\t' 'tolower($2) ~ /forzahorizon6\.exe/ {print $1}'; }
client_mode() {   # game (a silent client started by play) or window (started by open), empty when none runs
    [ -n "$(client_pids)" ] || return 0
    case "$(cut -d' ' -f1 "$MARKER" 2>/dev/null)" in game|direct) echo game ;; *) echo window ;; esac
}
live_sync() {   # msync or none: the mode of the server running in the prefix; empty when nothing runs
    [ -n "$(prefix_pids)" ] || return 0
    if [ "$(cut -d' ' -f2 "$MARKER" 2>/dev/null)" = msync ]; then echo msync; else echo none; fi
}
mark() { echo "$1 $2 $STEAM_ENV" > "$MARKER"; }   # mark <window|game|direct> <msync|none>, when a client is started
client_env_current() {   # the running client got this script's environment (STEAM_ENV); true when none runs
    [ -n "$(client_pids)" ] || return 0
    [ "$(cut -d' ' -f3 "$MARKER" 2>/dev/null)" = "$STEAM_ENV" ]
}
# A new process must use the sync mode of the server already running in the prefix, or it dies at start.
join_live_sync() {
    case "$(live_sync)" in
        msync) export WINEMSYNC=1 WINEESYNC=0 ;;
        none) export WINEMSYNC=0 WINEESYNC=0 ;;
    esac
}
# end_leftovers <mode>: programs left in the prefix (no Steam client, no game) with another sync mode than <mode>
# are ended, so the next start is not refused by their server.
end_leftovers() {
    [ -n "$(prefix_pids)" ] && [ -z "$(client_pids)" ] && [ -z "$(game_pids)" ] || return 0
    [ "$(live_sync)" = "$1" ] && return 0
    echo "  ending programs left in the Steam prefix with another sync mode"
    "$ENGINE/bin/wineserver" -k 2>/dev/null; sleep 1
}
# --- steps ---------------------------------------------------------------------------------------------------------
stop_client() {
    local pids n
    [ -n "$(client_pids)" ] || return 0
    echo "== stopping Steam (steam.exe -shutdown)"
    ( join_live_sync; "$ENGINE/bin/wine" "$STEAM_WIN" -shutdown >> "$LOGS/steam-shutdown.log" 2>&1 & )
    for n in $(seq 60); do [ -z "$(client_pids)" ] && break; sleep 0.5; done
    # its web helpers close a few seconds after steam.exe itself
    for n in $(seq 20); do [ -z "$(helper_pids)" ] && break; sleep 0.5; done
    pids="$(helper_pids)"
    if [ -n "$pids" ]; then
        echo "  Steam did not close by itself: ending its processes (the game, if any, is left alone)"
        kill $pids 2>/dev/null; sleep 3
        pids="$(helper_pids)"; [ -n "$pids" ] && kill -9 $pids 2>/dev/null
    fi
    # an idle prefix: let its wineserver go, so the next start picks its own sync mode
    if [ -z "$(game_pids)" ]; then
        "$ENGINE/bin/wineserver" -w >/dev/null 2>&1 & local w=$!
        for n in $(seq 20); do kill -0 "$w" 2>/dev/null || break; sleep 0.5; done
        { kill "$w" && wait "$w"; } 2>/dev/null
        [ -z "$(prefix_pids)" ] && "$ENGINE/bin/wineserver" -k 2>/dev/null
    fi
    return 0
}

cmd_prefix() {
    if [ -f "$PREFIX/system.reg" ]; then echo "prefix ready: $PREFIX"; return 0; fi
    echo "== creating the Steam prefix: $PREFIX"
    mkdir -p "$PREFIX" || mh_fail "cannot create $PREFIX"
    ( export WINEMSYNC=0 WINEESYNC=0; "$ENGINE/bin/wine" wineboot -i >> "$LOGS/steam-prefix.log" 2>&1; "$ENGINE/bin/wineserver" -w )
    [ -f "$PREFIX/system.reg" ] || mh_fail "wineboot did not create the prefix (see $LOGS/steam-prefix.log)"
    [ -f "$PREFIX/drive_c/windows/syswow64/ntdll.dll" ] || echo "WARN: the prefix has no 32-bit system folder"
    no_package_identity
    steamwebhelper_switches
    echo "prefix ready"
}

download_setup() {
    local url part="$SETUP.part" size
    mkdir -p "$(dirname "$SETUP")"
    for url in "${MIRRORS[@]}"; do
        echo "== downloading Steam's installer: $url"
        rm -f "$part"
        if ! curl -fL --retry 2 --connect-timeout 20 -sS -o "$part" "$url"; then
            echo "  failed, trying the next mirror"; continue
        fi
        size=$(stat -f %z "$part" 2>/dev/null || echo 0)
        if [ "$size" -lt 1000000 ] || [ "$(head -c 2 "$part")" != "MZ" ]; then
            echo "  not an installer ($size bytes$(grep -q -i '<html' "$part" && echo ', a web page')), trying the next mirror"; continue
        fi
        mv "$part" "$SETUP"; echo "  ok, $size bytes"; return 0
    done
    rm -f "$part"
    mh_fail "Steam's installer could not be downloaded from any of Valve's servers. A VPN, a proxy, a captive portal or a DNS filter that answers for Steam's servers gives exactly this; try another network."
}

cmd_install() {
    cmd_prefix
    if [ -f "$STEAM_EXE" ]; then echo "Steam is already installed in this prefix."; carry_over_game; return 0; fi
    [ -z "$(prefix_pids)" ] || mh_fail "programs are still running in the Steam prefix; stop them first"
    download_setup
    echo "== installing Steam (silent)"
    "$ENGINE/bin/wine" "$SETUP" /S >> "$LOGS/steam-install.log" 2>&1
    for _ in $(seq 120); do [ -f "$STEAM_EXE" ] && break; sleep 1; done
    "$ENGINE/bin/wineserver" -w >/dev/null 2>&1 & sleep 5; kill $! 2>/dev/null
    [ -f "$STEAM_EXE" ] || { mh_tail_errors "$LOGS/steam-install.log"; mh_fail "Steam's installer ended without installing steam.exe (see steam-install.log)"; }
    # the installer may start Steam; the next Open Steam starts it in the right mode
    stop_client >/dev/null 2>&1
    steamwebhelper_switches
    carry_over_game
    echo "Steam installed. Next: Open Steam. Its first start downloads and unpacks the full client (a few minutes), then"
    echo "sign in. Forza Horizon 6 is in your Library already if an earlier MetalHorizon had installed it; else install it there."
}

# A game an earlier MetalHorizon installed in its Steam prefix (Rosetta engine), cloned into this one: APFS clones (cp -c)
# share every block with the original until either side writes, so nothing is downloaded or duplicated and the original
# stays exactly as it was (Highball's SteamGameCarryOver). Its Steam record goes last, so Steam never finds a record
# before its files. Skipped, and Steam then installs the game, when there is none, it is not fully installed, this Steam
# has it already, or the clone is refused (another disk, not APFS).
carry_over_game() {
    [ -n "$LEGACY" ] && [ "$LEGACY" != "$PREFIX" ] || return 0
    local from="$LEGACY/drive_c/Program Files (x86)/Steam/steamapps" to="$STEAM_DIR/steamapps" record dir flags
    record="$from/appmanifest_$APPID.acf"
    [ -f "$record" ] || return 0
    [ -f "$to/appmanifest_$APPID.acf" ] && return 0
    flags="$(sed -n 's/^[[:space:]]*"StateFlags"[[:space:]]*"\([0-9]*\)".*/\1/p' "$record" | head -1)"
    dir="$(sed -n 's/^[[:space:]]*"installdir"[[:space:]]*"\([^"]*\)".*/\1/p' "$record" | head -1)"
    case "$dir" in ""|.|..|*/*) echo "  the earlier Steam's record names no usable game folder: Steam installs the game"; return 0 ;; esac
    if [ -z "$flags" ] || [ $(( flags & 4 )) -eq 0 ] || [ ! -d "$from/common/$dir" ]; then
        echo "  the earlier Steam's copy of the game is not fully installed: Steam installs it"; return 0
    fi
    [ -e "$to/common/$dir" ] && { echo "  this Steam already has the game's folder"; return 0; }
    echo "== cloning Forza Horizon 6 from the earlier Steam prefix (APFS clone: instant, no extra space)"
    mkdir -p "$to/common" || return 0
    if cp -cR "$from/common/$dir" "$to/common/$dir" 2>> "$LOGS/steam-prefix.log"; then
        cp "$record" "$to/appmanifest_$APPID.acf" && echo "  done: Steam finds the game installed (it only fetches what an update changed)"
    else
        rm -rf "$to/common/$dir"
        echo "  the clone was refused (another disk?): Steam installs the game instead"
    fi
    return 0
}

cmd_open() {
    [ -f "$STEAM_EXE" ] || mh_fail "Steam is not installed in this prefix: Install Steam first"
    # MH_STEAM_URL: a steam:// link Steam opens once it is up, such as steam://install/2483190 (Steam's own install
    # window for the game, its licence checked by Steam). Only steam:// links are passed on.
    local url="${MH_STEAM_URL:-}"
    case "$url" in steam://*) ;; *) url="" ;; esac
    steamwebhelper_switches
    # Steam's window and the game share one environment here: a running client, silent or not, just shows its window
    if [ -n "$(client_pids)" ]; then
        echo "== Steam is running: ${url:+opening $url, }bringing its window up"
        ( "$ENGINE/bin/wine" "$STEAM_WIN" "${url:-steam://open/main}" >> "$LOGS/steam-forward.log" 2>&1 & )
        return 0
    fi
    end_leftovers none
    carry_over_game
    echo "== opening Steam (native engine). Log: $LOGS/steam-window.log"
    mh_print_env
    mark window none
    ( cd "$STEAM_DIR" && exec "$ENGINE/bin/wine" "$STEAM_WIN" ${url:+"$url"} > "$LOGS/steam-window.log" 2>&1 & )
    sleep 3
    echo "Steam is starting. Its first start updates the client and can look frozen for a while."
}

manifest_value() {   # manifest_value <key>: a value of this game's appmanifest, empty when there is none
    local f
    for f in "$STEAM_DIR/steamapps/appmanifest_$APPID.acf" "$STEAM_DIR/SteamApps/appmanifest_$APPID.acf"; do
        [ -f "$f" ] && { sed -n "s/^[[:space:]]*\"$1\"[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$f" | head -1; return; }
    done
}

STRATEGY_FILE="$PREFIX/.metalhorizon-steam-strategy"

# The Steam client's own errors since <offset> in its output: a Steam client given D3DMetal for its web views aborts
# ("NSViewBackingLayer setDisplaySyncEnabled", a player's M4 on macOS 27.2).
client_aborted() {
    tail -c +$(( ${2:-0} + 1 )) "$1" 2>/dev/null | grep -q -E 'setDisplaySyncEnabled|Terminating app due to uncaught exception'
}

# wait_for_game <log> <offset> <minutes>: 0 when the game runs, 1 when the client aborted or vanished, 2 on timeout.
wait_for_game() {
    local log="$1" offset="$2" limit=$(( $3 * 60 )) waited=0 gone=0
    until [ -n "$(game_pids)" ]; do
        runtime_copies_aside   # brought back by wineboot when the client's start updated the prefix
        sleep 2; waited=$((waited + 2))
        [ $((waited % 60)) -eq 0 ] && echo "  waiting for the game to start ($((waited / 60)) min; Steam may be updating or signing in)"
        client_aborted "$log" "$offset" && { echo "  the Steam client stopped with an error"; return 1; }
        # Steam waits on a notice its silent client cannot show (issues #16, #17): no use waiting out the 5 minutes
        if [ $((waited % 10)) -eq 0 ] && console_since | grep -a -q "waiting for user response to ShowInterstitials"; then
            echo "  Steam is waiting for an answer to a pre-launch notice, which its silent client cannot show"
            return 4
        fi
        # Steam restarts itself after an update: only a client gone for 20 s in a row counts
        if [ -z "$(client_pids)" ]; then gone=$((gone + 1)); else gone=0; fi
        [ "$gone" -ge 10 ] && [ "$waited" -gt 30 ] && { echo "  the Steam client stopped"; return 1; }
        [ "$waited" -ge "$limit" ] && return 2
    done
    return 0
}

# game_finished <offset> <start> <attempt>: the game's run, the Neural Engine relaunch decision. 0 done, 3 relaunch.
# Called as the game appears. Issue #27 (Steam, M1 Pro, macOS 27.3): the run ended after 23 s with D3DMetal's Neural
# Engine failure in the log and no relaunch: the decision was taken the instant no game process was left, before the
# game's last lines reached the log through Steam's output (or a second game process took over), its 30 s counted
# Steam's own start, and Steam's notice restart had used one of the two relaunches.
ANE_RELAUNCHES=0
game_finished() {
    local offset="$1" start attempt="$3" elapsed quiet=0
    start=$(date +%s)   # from the game itself, not from Steam's start
    while :; do
        while [ -n "$(game_pids)" ]; do sleep 2; done
        # a game process handing over to another (or started again by Steam) shows up within seconds
        quiet=0
        while [ "$quiet" -lt 10 ] && [ -z "$(game_pids)" ]; do sleep 2; quiet=$((quiet + 2)); done
        [ -n "$(game_pids)" ] || break
    done
    elapsed=$(( $(date +%s) - start - quiet ))
    echo "== game closed after ${elapsed}s"
    # D3DMetal's Neural Engine abort happens in the first seconds; past 30 s its line is only the harmless message every
    # start prints, and the game closed for another reason (issues #11 and #12: relaunched for nothing at 117 s)
    if [ "$ANE_RELAUNCHES" -lt "${MH_RETRIES:-2}" ] && [ "$elapsed" -lt 30 ] && mh_ane_failure "$GAME_LOG" "$offset"; then
        ANE_RELAUNCHES=$((ANE_RELAUNCHES + 1))
        echo "== D3DMetal stopped while preparing the Neural Engine (com.apple.appleneuralengine Code=26): relaunching ($ANE_RELAUNCHES of ${MH_RETRIES:-2})"
        mh_mark_retried "$GAME_LOG"; sleep 3; return 3
    fi
    [ "$elapsed" -ge 30 ] && mh_ane_failure "$GAME_LOG" "$offset" && mh_mark_retried "$GAME_LOG" harmless
    return 0
}

# First way: Steam starts the game (-applaunch), from a silent client, whose environment the game inherits (the same
# as Steam's window here). Returns 1 when Steam could not start the game.
play_applaunch() {
    local attempt=0 start offset code minutes=30
    # someone who signed in already does not need 30 minutes: a hidden Steam dialog would wait forever
    [ -f "$STEAM_DIR/config/loginusers.vdf" ] && grep -q '"AccountName"' "$STEAM_DIR/config/loginusers.vdf" && minutes=5
    minutes="${MH_WAIT_MINUTES:-$minutes}"
    # a client kept for the second way is restarted, so the game is Steam's child again
    [ "$(cut -d' ' -f1 "$MARKER" 2>/dev/null)" = direct ] && stop_client && end_leftovers "$GAME_SYNC"
    local notices_handled=0
    while :; do
        attempt=$((attempt + 1)); start=$(date +%s)
        : >> "$GAME_LOG"; offset=$(mh_size "$GAME_LOG")
        console_mark
        if [ -n "$(client_pids)" ]; then
            echo "== launch $attempt: asking the running Steam client"
            ( join_live_sync; "$ENGINE/bin/wine" "$STEAM_WIN" -applaunch "$APPID" >> "$LOGS/steam-forward.log" 2>&1 & )
        else
            echo "== launch $attempt: a silent Steam client (web views without GPU) starts the game. Steam output: $GAME_LOG"
            # Steam's pre-launch notices ("controller recommended", Steam Input for a PlayStation pad...) wait for an
            # answer this silent client cannot show, and the game never starts (issues #16, #17): recorded as seen first,
            # while no client runs, as Steam records them once shown (Highball's SteamLaunchNotice).
            [ -x "${MH_APP_BINARY:-}" ] && "$MH_APP_BINARY" --steam-notices-seen "$STEAM_DIR" "$APPID" 2>/dev/null | sed 's/^/  /'
            mark game "$GAME_SYNC"
            ( cd "$STEAM_DIR" && export WINEDEBUG="$SIGNIN_TRACE" && "$ENGINE/bin/wine" "$STEAM_WIN" -silent \
                -applaunch "$APPID" 2>&1 | signin_filter >> "$GAME_LOG" & )
        fi
        wait_for_game "$GAME_LOG" "$offset" "$minutes"; code=$?
        if [ "$code" -eq 4 ] && [ "$notices_handled" -eq 0 ]; then
            # Steam writes its settings back when it exits: stopped first, then the notices recorded as seen, then a
            # cold start that reads them, as Steam does once a notice has been shown (Highball's SteamLaunchNotice)
            notices_handled=1
            echo "== recording Steam's pre-launch notices as seen, then starting Steam again"
            stop_client
            end_leftovers "$GAME_SYNC"
            [ -x "${MH_APP_BINARY:-}" ] && "$MH_APP_BINARY" --steam-notices-seen "$STEAM_DIR" "$APPID" 2>/dev/null | sed 's/^/  /'
            sleep 2
            continue
        fi
        [ "$code" -eq 0 ] || return 1
        echo "== game started (through Steam). Quit it from its own menu; Steam stays open in the background."
        game_finished "$offset" "$start" "$attempt"
        [ $? -eq 3 ] && continue
        return 0
    done
}

# Second way: Steam runs beside the game, silent, and MetalHorizon starts the game itself. The game gets its Steam ticket from that client: SteamAppId and SteamGameId tell
# its Steam library which game it is, as Steam does for the games it starts. From C:\Program Files (x86)\Steam, so
# the game's path check passes.
play_direct() {
    local dir attempt=0 start offset code waited=0
    dir="$(manifest_value installdir)"
    [ -n "$dir" ] && [ -f "$STEAM_DIR/steamapps/common/$dir/forzahorizon6.exe" ] || mh_fail "the game's files are not in Steam's library folder (steamapps/common/$dir)"
    if [ "$(cut -d' ' -f1 "$MARKER" 2>/dev/null)" != direct ] || [ -z "$(client_pids)" ]; then
        [ -z "$(client_pids)" ] || stop_client
        end_leftovers "$GAME_SYNC"
        echo "== starting Steam beside the game (silent)"
        mark direct "$GAME_SYNC"
        ( cd "$STEAM_DIR" && exec "$ENGINE/bin/wine" "$STEAM_WIN" -silent >> "$GAME_LOG" 2>&1 & )
        # the client signs in from its saved session; give it the time to be there for the game
        until [ "$waited" -ge 45 ]; do
            sleep 3; waited=$((waited + 3))
            [ -n "$(client_pids)" ] && [ "$waited" -ge 20 ] && break
        done
        [ -n "$(client_pids)" ] || { mh_tail_errors "$GAME_LOG"; mh_fail "the Steam client did not start"; }
    fi
    export SteamAppId="$APPID" SteamGameId="$APPID" SteamOverlayGameId="$APPID"
    while :; do
        attempt=$((attempt + 1)); start=$(date +%s)
        : >> "$GAME_LOG"; offset=$(mh_size "$GAME_LOG")
        echo "== launch $attempt: MetalHorizon starts the game, Steam beside it"
        runtime_copies_aside
        ( cd "$STEAM_DIR/steamapps/common/$dir" && export WINEDEBUG="$SIGNIN_TRACE" && "$ENGINE/bin/wine" "C:\\Program Files (x86)\\Steam\\steamapps\\common\\$dir\\forzahorizon6.exe" 2>&1 | signin_filter >> "$GAME_LOG" & )
        wait_for_game "$GAME_LOG" "$offset" 2; code=$?
        if [ "$code" -ne 0 ]; then mh_tail_errors "$GAME_LOG"; mh_fail "the game did not start"; fi
        echo "== game started. Quit it from its own menu; Steam stays open in the background."
        game_finished "$offset" "$start" "$attempt"
        [ $? -eq 3 ] && continue
        return 0
    done
}

cmd_play() {
    [ -f "$STEAM_EXE" ] || mh_fail "Steam is not installed in this prefix: Install Steam first"
    local flags; flags="$(manifest_value StateFlags)"
    [ -n "$flags" ] || mh_fail "Forza Horizon 6 is not in this prefix's Steam library: Open Steam, sign in and install it from your Library"
    [ $(( flags & 4 )) -ne 0 ] || mh_fail "Forza Horizon 6 is not fully installed yet (Steam state $flags): let Steam finish the download"
    if [ -n "${MH_DRY_RUN:-}" ]; then
        export -p | sed -n 's/^declare -x //p' | grep -E '^(WINE|MTL_|HB_|DYLD_|VKD3D_|DXVK_|VK_|FEX_|MESA_|GST_|MH_ROUTE)' | sort
        echo "sync: $GAME_SYNC"
        echo "steamwebhelper: $STEAMWEBHELPER_ARGS"
        echo "run: $ENGINE/bin/wine '$STEAM_WIN' -silent -applaunch $APPID"
        echo "fallback: Steam silent beside the game, then forzahorizon6.exe with SteamAppId=$APPID (strategy now: $(cat "$STRATEGY_FILE" 2>/dev/null || echo applaunch))"
        exit 0
    fi
    steamwebhelper_switches
    mh_native_first_settings
    echo "== MetalHorizon Play, Steam edition (appid $APPID, build $(manifest_value buildid)), $(date '+%Y-%m-%d %H:%M:%S')"
    echo "  engine: $("$ENGINE/bin/wine" --version 2>/dev/null); macOS $(sw_vers -productVersion), $(sysctl -n machdep.cpu.brand_string), $(( $(sysctl -n hw.memsize) / 1073741824 )) GB"
    mh_print_env
    if [ -n "$(game_pids)" ]; then
        echo "Forza Horizon 6 is already running: waiting for it to close."
    else
        if [ "$(client_mode)" = window ]; then stop_client
        elif ! client_env_current || { [ -n "$(client_pids)" ] && [ "$(live_sync)" != "$GAME_SYNC" ]; }; then
            # the game inherits the client's environment: an older one would give it the old sign-in (issue #21), and
            # one in the other sync mode would give it that mode
            echo "== the running Steam client was started with other settings (an older MetalHorizon, or the other sync mode): restarting it"
            stop_client
        fi
        end_leftovers "$GAME_SYNC"
        mh_crash_to_log
        local strategy
        # Steam starts the game every time: only it hands the game its ticket. The second way (MetalHorizon starts the
        # game beside Steam) is a fallback for this Play only and is never remembered: remembered, it ran every later
        # Play without a ticket, and the game closed after about two minutes (issues #11 and #12).
        rm -f "$STRATEGY_FILE"
        strategy="${MH_STEAM_STRATEGY:-applaunch}"
        [ "$strategy" = direct ] || strategy=applaunch
        if [ "$strategy" = applaunch ]; then
            if play_applaunch; then echo applaunch > "$STRATEGY_FILE"; mh_tail_errors "$GAME_LOG"; return 0; fi
            # The silent client stopped or never started the game (issue #16). What it said goes in the run's log, and
            # it gets one more try from a clean state (a client that updated itself, or a stale one, is the usual
            # reason) before MetalHorizon starts the game itself, which gives the game no Steam ticket.
            echo "== Steam's last lines:"
            tail -c 6000 "$GAME_LOG" 2>/dev/null | grep -a -v '^[[:space:]]*$' | tail -12 | cut -c1-300 | sed 's/^/  | /'
            # Steam's own account of the launch (its console log): the game's launch steps only, no account lines
            echo "== Steam's own log about this launch (logs/console_log.txt):"
            console_since | grep -a -E "AppID $APPID|LaunchApp|ShowInterstitials" | tail -15 | cut -c1-300 | sed 's/^/  | /'
            echo "== trying Steam once more, from a clean start"
            stop_client
            end_leftovers "$GAME_SYNC"
            sleep 3
            if play_applaunch; then echo applaunch > "$STRATEGY_FILE"; mh_tail_errors "$GAME_LOG"; return 0; fi
            echo "== Steam could not start the game itself: MetalHorizon starts it, with Steam running beside it"
            stop_client
            end_leftovers "$GAME_SYNC"
        fi
        local direct_from; : >> "$GAME_LOG"; direct_from=$(mh_size "$GAME_LOG")
        local direct_start; direct_start=$(date +%s)
        play_direct
        if [ $(( $(date +%s) - direct_start )) -lt 300 ]; then
            echo "STOP: started beside Steam, the game closed within minutes: Steam has to start it. Open Steam, check you are signed in and the game is installed, then Play."
        fi
        # started directly, the game got no Steam ticket (E:0-0-L-8, "Initialization failed", its own sign-in prompt):
        # this way is not kept; the next Play goes through Steam again (-applaunch), which hands the ticket
        if tail -c +"$((direct_from + 1))" "$GAME_LOG" 2>/dev/null | grep -a -q -E 'E:0-0-L-8|Initialization failed'; then
            echo "== the game started this way got no Steam ticket (E:0-0-L-8): the next Play goes through Steam again"
            rm -f "$STRATEGY_FILE"
        fi
    fi
    while [ -n "$(game_pids)" ]; do sleep 2; done
    mh_tail_errors "$GAME_LOG"
    return 0
}

cmd_status() {
    local flags signed=no mode
    [ -f "$STEAM_DIR/config/loginusers.vdf" ] && grep -q '"AccountName"' "$STEAM_DIR/config/loginusers.vdf" && signed=yes
    flags="$(manifest_value StateFlags)"; mode="$(client_mode)"
    echo "prefix=$([ -f "$PREFIX/system.reg" ] && echo yes || echo no)"
    echo "prefix_32bit=$([ -f "$PREFIX/drive_c/windows/syswow64/ntdll.dll" ] && echo yes || echo no)"
    echo "engine_32bit=$([ -f "$ENGINE/lib/wine/i386-windows/ntdll.dll" ] && echo yes || echo no)"
    echo "steam_installed=$([ -f "$STEAM_EXE" ] && echo yes || echo no)"
    echo "client_running=$([ -n "$mode" ] && echo yes || echo no)"
    echo "client_mode=${mode:-none}"
    echo "signed_in_once=$signed"
    echo "game_installed=$([ -n "$flags" ] && [ $(( flags & 4 )) -ne 0 ] && echo yes || echo no)"
    echo "game_state_flags=${flags:-none}"
    echo "game_build=$(manifest_value buildid)"
    echo "game_running=$([ -n "$(game_pids)" ] && echo yes || echo no)"
}

case "$ACTION" in
    prefix) cmd_prefix ;;
    install) cmd_install ;;
    open) cmd_open ;;
    play) cmd_play ;;
    stop) stop_client; echo "Steam stopped." ;;
    status) cmd_status ;;
    *) mh_fail "unknown action $ACTION (prefix, install, open, play, stop, status)" ;;
esac
