#!/system/bin/sh
# Undo runtime changes and disable the boot hook. Files are kept for inspection.
SD=$(cd "$(dirname "$0")" && pwd)
REPO="$SD/.."
. "$REPO/scripts/lib.sh"
require_root
load_config

"$ROUTER_DIR/rollback.sh"
MODDIR="/data/adb/modules/$MODULE_ID"
[ -f "$MODDIR/service.sh" ] && mv "$MODDIR/service.sh" "$MODDIR/service.sh.disabled"
echo "Boot hook disabled. Delete $MODDIR and $ROUTER_DIR manually if desired."
