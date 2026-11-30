#!/system/bin/sh
# Main router: USB Ethernet (DHCP WAN) -> standalone 5GHz/2.4GHz AP on swlan0.
# Config: /data/adb/router/config.env
SD=$(cd "$(dirname "$0")" && pwd)
. "$SD/lib.sh"
require_root
load_config

log "=== router start ==="

# Resolve WAN/AP/gateway/DNS and render hostapd + udhcpd configs.
"$SD/generate-configs.sh" >> "$LOG_FILE" 2>&1 || {
  log "router: config generation failed"
  exit 1
}
. "$ROUTER_DIR/runtime.env"

# Stop any previous instances before starting fresh.
[ -f "$PID_DIR/hostapd.pid" ] && kill "$(cat "$PID_DIR/hostapd.pid")" 2>/dev/null
[ -f "$PID_DIR/udhcpd.pid" ] && kill "$(cat "$PID_DIR/udhcpd.pid")" 2>/dev/null
pkill -f "hostapd.conf" 2>/dev/null
pkill -f "udhcpd.conf" 2>/dev/null
pkill -f "dnsmasq" 2>/dev/null
sleep 2

# Access point. -B crashes on some vendor hostapd builds; nohup foreground
# with the vendor-owned ctrl_interface is the portable form.
if [ "$HOSTAPD_DAEMON" = 1 ]; then
  "$HOSTAPD_BIN_RESOLVED" -B "$ROUTER_DIR/hostapd.conf" >> "$LOG_FILE" 2>&1
else
  nohup "$HOSTAPD_BIN_RESOLVED" -d "$ROUTER_DIR/hostapd.conf" >/dev/null 2>&1 &
fi
echo $! > "$PID_DIR/hostapd.pid"
log "hostapd launched: $HOSTAPD_BIN_RESOLVED (pid $(cat "$PID_DIR/hostapd.pid"))"
sleep 12

# LAN address on the AP interface.
if ! ip -4 addr show "$AP_IF" 2>/dev/null | grep -q "$LAN_IP/24"; then
  ip addr add "$LAN_IP/24" dev "$AP_IF" 2>/dev/null
fi
ip link set "$AP_IF" up 2>/dev/null
ip -4 addr show "$AP_IF" 2>/dev/null | grep "inet " >> "$LOG_FILE"

# Optional DNS sinkhole. Start before DHCP so every new lease gets a live
# local DNS resolver. The generated udhcpd config hands out LAN_IP when enabled.
if [ "$ADBLOCK_ENABLED" = 1 ]; then
  "$SD/start-adguard.sh" >> "$LOG_FILE" 2>&1 || log "router: adguard start failed"
fi

# DHCP server. A local DNS sinkhole is used when enabled; otherwise clients
# use the detected upstream DNS. Broken dnsmasq on some kernels is avoided.
"$BUSYBOX_BIN_RESOLVED" udhcpd "$ROUTER_DIR/udhcpd.conf" >> "$LOG_FILE" 2>&1
log "udhcpd launched: $BUSYBOX_BIN_RESOLVED"

ensure_forwarding
ensure_fallback_wan
ensure_dns_dnat
ensure_rules
restore_adb

log "forwarding enabled, NAT and routing installed"
log "=== router up ==="
