#!/bin/bash
# Opens one of Wine's own tools in the edition's prefix, from MetalHorizon's Tools menu:
#   joycpl    Wine's Game Controllers panel (each pad, its buttons and axes, live): what the game will see
#   winecfg   Wine's configuration
#   bash metalhorizon-tool.sh joycpl|winecfg     (MH_NATIVE, MH_PREFIX and the variables of metalhorizon-common.sh)
# On Blackwell Engine Native, the one engine: no msync there, so the tool joins whatever already runs in the prefix.
set -u
. "$(dirname "$0")/metalhorizon-common.sh"
TOOL="${1:-joycpl}"
PREFIX="${MH_PREFIX:?}"
mh_native_engine_env
[ -x "$ENGINE/bin/wine" ] || mh_fail "Blackwell Engine Native is not installed ($ENGINE)"
[ -f "$PREFIX/system.reg" ] || mh_fail "no Wine prefix yet in $PREFIX: Play once (Xbox, Local) or Install Steam first"
export WINEPREFIX="$PREFIX"
[ "${MH_GAMEINPUT:-0}" = "1" ] && export WINE_GAMEINPUT=1
case "$TOOL" in
    joycpl) exec "$ENGINE/bin/wine" control joy.cpl ;;
    winecfg) exec "$ENGINE/bin/wine" winecfg ;;
    *) mh_fail "unknown tool $TOOL (joycpl, winecfg)" ;;
esac
