#!/system/bin/sh
# Self-healing watchdog. Started only through start-watchdog.sh (single instance).
SD=$(cd "$(dirname "$0")" && pwd)
. "$SD/lib.sh"
require_root
load_config

WDPID="$PID_DIR/watchdog.lock.pid"
echo $$ > "$WDPID"
trap 'rm -f "$WDPID"' EXIT INT TERM

hostapd_alive() {
  _p=$(cat "$PID_DIR/hostapd.pid" 2>/dev/null)
  [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null && return 0
  _p=$(pidof hostapd 2>/dev/null | sed -n '1s/ .*//p')
  [ -n "$_p" ] && { echo "$_p" > "$PID_DIR/hostapd.pid"; return 0; }
  return 1
}

udhcpd_alive() {
  _p=$(cat "$PID_DIR/udhcpd.pid" 2>/dev/null)
  [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null && return 0
  for _x in $(ps -A 2>/dev/null | grep -i busybox | sed -n 's/^ *root *\([0-9]*\).*/\1/p'); do
    _c=$(tr '\0' ' ' < "/proc/$_x/cmdline" 2>/dev/null)
    case "$_c" in *udhcpd*) echo "$_x" > "$PID_DIR/udhcpd.pid"; return 0 ;; esac
  done
  return 1
}

adguard_listening() {
  [ "$ADBLOCK_ENABLED" = 1 ] || return 0
  ss -ulnp 2>/dev/null | grep -q "$LAN_IP:53"
}

start_hostapd() {
  if [ "$HOSTAPD_DAEMON" = 1 ]; then
    "$HOSTAPD_BIN_RESOLVED" -B "$ROUTER_DIR/hostapd.conf" >> "$LOG_FILE" 2>&1
  else
    nohup "$HOSTAPD_BIN_RESOLVED" -d "$ROUTER_DIR/hostapd.conf" >/dev/null 2>&1 &
  fi
  echo $! > "$PID_DIR/hostapd.pid"
}

sleep "$WATCHDOG_INTERVAL"
while true; do
  [ -f "$ROUTER_DIR/runtime.env" ] || "$SD/generate-configs.sh" >> "$LOG_FILE" 2>&1
  . "$ROUTER_DIR/runtime.env"

  if ! hostapd_alive; then
    log "watchdog: hostapd down, restarting"
    pkill -f "hostapd.conf" 2>/dev/null
    sleep 2
    start_hostapd
  fi

  if ! ip -4 addr show "$AP_IF" 2>/dev/null | grep -q "$LAN_IP/24"; then
    log "watchdog: restoring $LAN_IP on $AP_IF"
    ip addr add "$LAN_IP/24" dev "$AP_IF" 2>/dev/null
    ip link set "$AP_IF" up 2>/dev/null
  fi

  if [ "$ADBLOCK_ENABLED" = 1 ]; then
    if ! adguard_listening; then
      log "watchdog: adguard DNS down, restarting"
      for _p in $(pidof AdGuardHome 2>/dev/null); do kill "$_p" 2>/dev/null; done
      rm -f "$PID_DIR/adguard.pid"
      sleep 2
      "$SD/start-adguard.sh" >> "$LOG_FILE" 2>&1
    elif [ ! -f "$PID_DIR/adguard.pid" ] || \
         ! kill -0 "$(cat "$PID_DIR/adguard.pid" 2>/dev/null)" 2>/dev/null; then
      _p=$(pidof AdGuardHome 2>/dev/null | awk '{print $1}')
      [ -n "$_p" ] && echo "$_p" > "$PID_DIR/adguard.pid"
    fi
  fi

  if ! udhcpd_alive; then
    log "watchdog: udhcpd down, restarting"
    pkill -f "udhcpd.conf" 2>/dev/null
    sleep 1
    "$BUSYBOX_BIN_RESOLVED" udhcpd "$ROUTER_DIR/udhcpd.conf" >> "$LOG_FILE" 2>&1
  fi

  # Recreate eth0 if the USB host port dropped. Log once, then keep AP clients
  # online through the STA if the adapter is physically gone.
  _w=$(detect_wan)
  if [ -z "$_w" ]; then
    if [ ! -f "$PID_DIR/wan-missing.flag" ]; then
      log "watchdog: WAN missing, forcing USB host mode / using STA fallback"
      : > "$PID_DIR/wan-missing.flag"
    fi
    echo ON > /sys/devices/virtual/host_notify/usb_otg/mode 2>/dev/null
    [ -e /sys/devices/virtual/host_notify/usb_otg/booster ] && \
      echo ON > /sys/devices/virtual/host_notify/usb_otg/booster 2>/dev/null
  else
    rm -f "$PID_DIR/wan-missing.flag" 2>/dev/null
  fi

  ensure_forwarding
  ensure_fallback_wan
  ensure_dns_dnat
  ensure_rules
  sleep "$WATCHDOG_INTERVAL"
done
