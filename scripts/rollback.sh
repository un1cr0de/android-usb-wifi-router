#!/system/bin/sh
# Stop the router and undo its runtime changes. Does not touch ROM partitions.
SD=$(cd "$(dirname "$0")" && pwd)
. "$SD/lib.sh"
require_root
load_config
[ -f "$ROUTER_DIR/runtime.env" ] && . "$ROUTER_DIR/runtime.env"

log "=== rollback start ==="

# Stop watchdog first so it cannot re-apply anything.
[ -f "$PID_DIR/watchdog.lock.pid" ] && kill "$(cat "$PID_DIR/watchdog.lock.pid")" 2>/dev/null
rm -f "$PID_DIR/watchdog.lock.pid" 2>/dev/null
pkill -f "watchdog.sh" 2>/dev/null
pkill -f "hostapd.conf" 2>/dev/null
pkill -f "udhcpd.conf" 2>/dev/null
for _p in $(pidof AdGuardHome 2>/dev/null); do kill "$_p" 2>/dev/null; done
rm -f "$PID_DIR/adguard.pid" 2>/dev/null
[ -f "$PID_DIR/hostapd.pid" ] && kill "$(cat "$PID_DIR/hostapd.pid")" 2>/dev/null
[ -f "$PID_DIR/udhcpd.pid" ] && kill "$(cat "$PID_DIR/udhcpd.pid")" 2>/dev/null
sleep 2

ip addr del "$LAN_IP/24" dev "$AP_IF" 2>/dev/null
iptables -t nat -D POSTROUTING -s "$LAN_NET" -o "$WAN_IF" -j MASQUERADE 2>/dev/null
iptables -D FORWARD -i "$AP_IF" -o "$WAN_IF" -j ACCEPT 2>/dev/null
iptables -D FORWARD -i "$WAN_IF" -o "$AP_IF" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null
if [ -n "$FALLBACK_WAN" ] && [ "$FALLBACK_WAN" != "$WAN_IF" ]; then
  iptables -t nat -D POSTROUTING -s "$LAN_NET" -o "$FALLBACK_WAN" -j MASQUERADE 2>/dev/null
  iptables -D FORWARD -i "$AP_IF" -o "$FALLBACK_WAN" -j ACCEPT 2>/dev/null
  iptables -D FORWARD -i "$FALLBACK_WAN" -o "$AP_IF" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null
fi
iptables -t nat -D PREROUTING -i "$AP_IF" -p udp --dport 53 \
  -j DNAT --to-destination "$LAN_IP:53" 2>/dev/null
iptables -t nat -D PREROUTING -i "$AP_IF" -p tcp --dport 53 \
  -j DNAT --to-destination "$LAN_IP:53" 2>/dev/null

ip rule del priority "$RULE_PRI_LAN" 2>/dev/null
ip rule del priority "$RULE_PRI_WAN" 2>/dev/null
ip rule del priority 500 2>/dev/null
ip rule del from "$LAN_NET" lookup 1027 priority 5000 2>/dev/null
ip route del default via "$GATEWAY" dev "$WAN_IF" table main 2>/dev/null
ip route del default via "$GATEWAY" dev "$WAN_IF" table "$WAN_TABLE" 2>/dev/null

# Restore the newest dated backup for each config we replaced.
for _f in config.env hostapd.conf udhcpd.conf; do
  _b=$(ls -1 "$ROUTER_DIR/$_f.bak."* 2>/dev/null | tail -1)
  [ -n "$_b" ] && cp -a "$_b" "$ROUTER_DIR/$_f"
done
_b=$(ls -1 "$ADBLOCK_DIR/AdGuardHome.yaml.bak."* 2>/dev/null | tail -1)
[ -n "$_b" ] && cp -a "$_b" "$ADBLOCK_DIR/AdGuardHome.yaml"

log "=== rollback complete ==="
echo "rollback complete"
