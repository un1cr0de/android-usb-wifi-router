#!/system/bin/sh
# Single-instance launcher. Double-fork + setsid + nohup, all fds detached.
# Safe to call from boot service.sh or by hand; never spawns duplicates.
SD=$(cd "$(dirname "$0")" && pwd)
. "$SD/lib.sh"
load_config

PIDF="$PID_DIR/watchdog.lock.pid"
if [ -f "$PIDF" ]; then
  _p=$(cat "$PIDF" 2>/dev/null)
  if [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null; then
    echo "watchdog already running (pid $_p)"
    exit 0
  fi
fi
rm -f "$PIDF" 2>/dev/null

( setsid nohup "$SD/watchdog.sh" >> "$LOG_FILE" 2>&1 </dev/null & ) &
echo "watchdog launch requested"
exit 0
