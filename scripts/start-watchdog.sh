#!/system/bin/sh
# Single-instance launcher. Double-fork + setsid + nohup, all fds detached.
# Safe to call from boot service.sh or by hand; never spawns duplicates.
SD=$(cd "$(dirname "$0")" && pwd)
. "$SD/lib.sh"
load_config

PIDF="$PID_DIR/watchdog.lock.pid"
# Also catch a watchdog whose PID file was lost or overwritten at boot.
_p=$(ps -A -o pid,ppid,args 2>/dev/null | awk -v s="$SD/watchdog.sh" \
  '($3=="sh" || $3=="/system/bin/sh") && $4==s {print $1; exit}')
if [ -n "$_p" ]; then
  echo "$_p" > "$PIDF"
  echo "watchdog already running (pid $_p)"
  exit 0
fi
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
