#!/system/bin/sh
# Boot entry point. Runs after Android finishes booting; all real work lives
# in /data/adb/router so the module itself can be replaced independently.
LOG=/data/local/tmp/router.log
log() { echo "$(date +%Y-%m-%d' '%H:%M:%S) module: $*" >> "$LOG"; }

while [ "$(getprop sys.boot_completed)" != "1" ]; do
  sleep 5
done

BOOT_DELAY=15
[ -f /data/adb/router/config.env ] && . /data/adb/router/config.env
sleep "$BOOT_DELAY"

if [ ! -x /data/adb/router/router.sh ]; then
  log "ERROR: /data/adb/router/router.sh missing"
  exit 1
fi

log "boot completed, launching router"
/data/adb/router/router.sh
/data/adb/router/start-watchdog.sh
log "boot launch complete"
