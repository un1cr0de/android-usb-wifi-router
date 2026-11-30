#!/system/bin/sh
# Shared helpers for the universal USB-Ethernet -> Wi-Fi AP router.
# POSIX-ish shell (mksh/toybox sh). No /system, /vendor or /boot writes.

LOG_FILE="${LOG_FILE:-/data/local/tmp/router.log}"
PID_DIR="${PID_DIR:-/data/local/tmp}"
ROUTER_DIR="${ROUTER_DIR:-/data/adb/router}"

# Defaults; config.env overrides these when sourced after this file.
: "${SSID:=SAP5Ghz}"
: "${PASSWORD:=valkyrie}"
: "${BAND:=5}"
: "${CHANNEL:=149}"
: "${FREQUENCY:=5745}"
: "${COUNTRY:=ID}"
: "${HOSTAPD_CTRL:=/data/vendor/wifi/hostapd/ctrl}"
: "${HOSTAPD_DAEMON:=0}"
: "${WAN_IF:=auto}"
: "${FALLBACK_WAN:=wlan0}"        # STA backhaul when USB Ethernet is physically absent
: "${AP_IF:=auto}"
: "${WAN_TABLE:=auto}"
: "${GATEWAY:=auto}"
: "${LAN_IP:=192.168.43.1}"
: "${LAN_NET:=192.168.43.0/24}"
: "${LAN_MASK:=255.255.255.0}"
: "${DHCP_START:=192.168.43.10}"
: "${DHCP_END:=192.168.43.200}"
: "${LEASE_TIME:=43200}"
: "${DNS_MODE:=upstream}"
: "${CUSTOM_DNS:=}"
: "${ADBLOCK_ENABLED:=0}"
: "${ADBLOCK_PROFILE:=heavy}"          # heavy = HaGeZi PRO++ + TIF Mini, basic = AdGuard only
: "${ADBLOCK_VERSION:=v1.0.0}"
: "${ADBLOCK_ARCH:=auto}"
: "${ADBLOCK_BIN:=auto}"
: "${ADBLOCK_DIR:=$ROUTER_DIR/adguard}"
: "${ADBLOCK_WEB:=127.0.0.1:3000}"     # web UI is never exposed to the LAN
: "${ADBLOCK_UPSTREAM:=auto}"
: "${ADBLOCK_PASSWORD_HASH:=}"
[ -z "$ADBLOCK_PASSWORD_HASH" ] && ADBLOCK_PASSWORD_HASH='$2a$10$ljJTfr0E70d6kvMNEEzRXukEAjgnbBV0q5Fa6kwqkU2hZ2Sj7Tm/S'
: "${HOSTAPD_BIN:=auto}"
: "${BUSYBOX_BIN:=auto}"
: "${MODULE_ID:=usb_wifi_router}"
: "${BOOT_DELAY:=15}"
: "${WATCHDOG_INTERVAL:=15}"
: "${AUTO_ADB:=1}"
: "${ADB_PORT:=5555}"
: "${RULE_PRI_LAN:=30000}"
: "${RULE_PRI_WAN:=30500}"

log() {
  echo "$(date +%Y-%m-%d' '%H:%M:%S) $*" >> "$LOG_FILE" 2>/dev/null
}

is_root() { [ "$(id -u)" = "0" ]; }

require_root() {
  is_root && return 0
  echo "ERROR: run as root (su)" >&2
  exit 1
}

load_config() {
  CONFIG_FILE="$ROUTER_DIR/config.env"
  [ -f "$CONFIG_FILE" ] || CONFIG_FILE="$ROUTER_DIR/config.env.example"
  [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
  [ -f "$ROUTER_DIR/runtime.env" ] && . "$ROUTER_DIR/runtime.env"
}

# Detect a WAN interface with carrier. WAN_IF=auto uses detection.
detect_wan() {
  if [ -n "$WAN_IF" ] && [ "$WAN_IF" != auto ] && ip link show "$WAN_IF" >/dev/null 2>&1; then
    echo "$WAN_IF"
    return 0
  fi
  for _d in /sys/class/net/*; do
    _n=${_d##*/}
    case "$_n" in
      lo|wlan*|swlan*|p2p*|rmnet*|epdg*|sit*|ip6tnl*|umts*|dummy*|ifb*) continue ;;
    esac
    [ -r "$_d/carrier" ] || continue
    [ "$(cat "$_d/carrier" 2>/dev/null)" = "1" ] || continue
    _op=$(cat "$_d/operstate" 2>/dev/null)
    [ "$_op" = "up" ] || [ "$_op" = "unknown" ] || continue
    echo "$_n"
    return 0
  done
  return 1
}

# Force Samsung-style USB host mode if the WAN interface vanished.
ensure_wan() {
  _w=$(detect_wan)
  if [ -z "$_w" ] && [ -e /sys/devices/virtual/host_notify/usb_otg/mode ]; then
    log "WAN missing, forcing USB host mode"
    echo ON > /sys/devices/virtual/host_notify/usb_otg/mode 2>/dev/null
    if [ -e /sys/devices/virtual/host_notify/usb_otg/booster ]; then
      echo ON > /sys/devices/virtual/host_notify/usb_otg/booster 2>/dev/null
    fi
    sleep 5
    _w=$(detect_wan)
  fi
  if [ -z "$_w" ] && [ -n "$FALLBACK_WAN" ] && [ "$FALLBACK_WAN" != auto ]; then
    if ip -4 addr show "$FALLBACK_WAN" 2>/dev/null | grep -q "inet "; then
      log "WAN missing, using STA fallback $FALLBACK_WAN"
      WAN_IF="$FALLBACK_WAN"
      return 0
    fi
  fi
  [ -n "$_w" ] || return 1
  WAN_IF="$_w"
  return 0
}

ensure_ap_if() {
  if [ "$AP_IF" != auto ] && [ -n "$AP_IF" ]; then
    ip link show "$AP_IF" >/dev/null 2>&1 && return 0
  fi
  if ip link show swlan0 >/dev/null 2>&1; then
    AP_IF=swlan0
    return 0
  fi
  # Many ROMs create swlan0 only when a softap start is attempted. The
  # framework may fail to finish a 5GHz AP, but the interface usually remains
  # and can then be driven by our standalone hostapd.
  if command -v cmd >/dev/null 2>&1; then
    command -v svc >/dev/null 2>&1 && svc wifi enable >/dev/null 2>&1
    settings put global wifi_ap_ssid "$SSID" >/dev/null 2>&1
    settings put global wifi_ap_operating_band 1 >/dev/null 2>&1
    settings put global wifi_ap_channel "$CHANNEL" >/dev/null 2>&1
    cmd wifi stop-softap >/dev/null 2>&1
    cmd wifi force-softap-band enabled "$BAND" >/dev/null 2>&1
    cmd wifi force-softap-channel enabled "$FREQUENCY" >/dev/null 2>&1
    cmd wifi start-softap "$SSID" wpa2 "$PASSWORD" -b "$BAND" -f "$FREQUENCY" >/dev/null 2>&1
    sleep 8
    if ip link show swlan0 >/dev/null 2>&1; then
      AP_IF=swlan0
      return 0
    fi
  fi
  return 1
}

detect_gateway() {
  if [ -n "$GATEWAY" ] && [ "$GATEWAY" != auto ]; then
    echo "$GATEWAY"
    return 0
  fi
  _g=$(getprop "dhcp.$WAN_IF.gateway" 2>/dev/null)
  case "$_g" in ""|0.0.0.0) _g="" ;; esac
  [ -n "$_g" ] || _g=$(ip route show table all 2>/dev/null | grep -m1 "default via .*dev $WAN_IF" | sed -n 's/.*default via \([^ ]*\).*/\1/p')
  [ -n "$_g" ] && { echo "$_g"; return 0; }
  return 1
}

detect_dns() {
  if [ "$DNS_MODE" = custom ] && [ -n "$CUSTOM_DNS" ]; then
    echo "$CUSTOM_DNS"
    return 0
  fi
  _d=$(getprop "dhcp.$WAN_IF.dns1" 2>/dev/null)
  case "$_d" in ""|0.0.0.0) _d="" ;; esac
  [ -n "$_d" ] || _d=$(detect_gateway)
  [ -n "$_d" ] && { echo "$_d"; return 0; }
  return 1
}

detect_table() {
  if [ -n "$WAN_TABLE" ] && [ "$WAN_TABLE" != auto ]; then
    echo "$WAN_TABLE"
    return 0
  fi
  _t=$(ip rule show 2>/dev/null | grep -m1 "$WAN_IF" | sed -n 's/.*lookup \([^ ]*\).*/\1/p')
  [ -z "$_t" ] && _t=$(grep -m1 " $WAN_IF\$" /etc/iproute2/rt_tables 2>/dev/null | sed -n 's/^\([0-9][0-9]*\).*/\1/p')
  echo "${_t:-main}"
}

find_hostapd() {
  for _p in "$HOSTAPD_BIN" /vendor/bin/hw/hostapd /vendor/bin/hostapd /system/bin/hostapd /sbin/hostapd; do
    [ "$_p" = auto ] && continue
    [ -n "$_p" ] && [ -x "$_p" ] && { echo "$_p"; return 0; }
  done
  command -v hostapd 2>/dev/null
}

find_busybox() {
  for _p in "$BUSYBOX_BIN" /data/adb/magisk/busybox /data/adb/busybox /system/xbin/busybox /system/bin/busybox /su/xbin/busybox; do
    [ "$_p" = auto ] && continue
    [ -n "$_p" ] && [ -x "$_p" ] || continue
    if "$_p" --list 2>/dev/null | grep -qx udhcpd || "$_p" udhcpd --help >/dev/null 2>&1; then
      echo "$_p"
      return 0
    fi
  done
  return 1
}

adguard_arch() {
  [ -n "$ADBLOCK_ARCH" ] && [ "$ADBLOCK_ARCH" != auto ] && { echo "$ADBLOCK_ARCH"; return 0; }
  _abi=$(getprop ro.product.cpu.abi 2>/dev/null)
  [ -z "$_abi" ] && _abi=$(uname -m 2>/dev/null)
  case "$_abi" in
    arm64-v8a|aarch64|arm64) echo arm64 ;;
    armeabi-v7a|armv7l|arm*) echo armv7 ;;
    x86_64|amd64) echo amd64 ;;
    x86|i686) echo 386 ;;
    *) echo arm64 ;;
  esac
}

adguard_download_url() {
  echo "https://github.com/AdguardTeam/AdGuardHome/releases/download/$ADBLOCK_VERSION/AdGuardHome_linux_$(adguard_arch).tar.gz"
}

adguard_bin() {
  for _p in "$ADBLOCK_BIN" "$ADBLOCK_DIR/AdGuardHome" "$ROUTER_DIR/adguard/AdGuardHome"; do
    [ "$_p" = auto ] && continue
    [ -n "$_p" ] && [ -x "$_p" ] && { echo "$_p"; return 0; }
  done
  return 1
}

# Redirect all AP-client port-53 traffic to the local sinkhole. This catches
# clients that still have the old upstream DNS address in a cached lease.
ensure_dns_dnat() {
  [ "$ADBLOCK_ENABLED" = 1 ] || return 0
  iptables -t nat -C PREROUTING -i "$AP_IF" -p udp --dport 53 \
    -j DNAT --to-destination "$LAN_IP:53" 2>/dev/null || \
    iptables -t nat -I PREROUTING 1 -i "$AP_IF" -p udp --dport 53 \
      -j DNAT --to-destination "$LAN_IP:53" 2>/dev/null
  iptables -t nat -C PREROUTING -i "$AP_IF" -p tcp --dport 53 \
    -j DNAT --to-destination "$LAN_IP:53" 2>/dev/null || \
    iptables -t nat -I PREROUTING 1 -i "$AP_IF" -p tcp --dport 53 \
      -j DNAT --to-destination "$LAN_IP:53" 2>/dev/null
}

# If the USB Ethernet adapter disappears (hub reset, unplugged OTG cable),
# keep AP clients online through the phone's existing Wi-Fi STA. This never
# changes the STA address or adb-over-Wi-Fi; it only adds a NAT escape path.
ensure_fallback_wan() {
  [ -n "$FALLBACK_WAN" ] || return 0
  [ "$FALLBACK_WAN" != "$WAN_IF" ] || return 0
  if ip -4 addr show "$WAN_IF" 2>/dev/null | grep -q "inet "; then
    iptables -t nat -D POSTROUTING -s "$LAN_NET" -o "$FALLBACK_WAN" -j MASQUERADE 2>/dev/null
    return 0
  fi
  if ! ip -4 addr show "$FALLBACK_WAN" 2>/dev/null | grep -q "inet "; then
    return 0
  fi
  iptables -t nat -C POSTROUTING -s "$LAN_NET" -o "$FALLBACK_WAN" -j MASQUERADE 2>/dev/null || \
    iptables -t nat -A POSTROUTING -s "$LAN_NET" -o "$FALLBACK_WAN" -j MASQUERADE 2>/dev/null
  iptables -C FORWARD -i "$AP_IF" -o "$FALLBACK_WAN" -j ACCEPT 2>/dev/null || \
    iptables -I FORWARD 1 -i "$AP_IF" -o "$FALLBACK_WAN" -j ACCEPT 2>/dev/null
  iptables -C FORWARD -i "$FALLBACK_WAN" -o "$AP_IF" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || \
    iptables -I FORWARD 1 -i "$FALLBACK_WAN" -o "$AP_IF" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null
}

escape_sed() {
  ESCAPED=$(printf '%s' "$1" | sed 's/[&|\\]/\\&/g')
}

replace_token() {
  _f=$1 _key=$2 _val=$3
  escape_sed "$_val"
  sed "s|$_key|$ESCAPED|g" "$_f" > "$_f.tmp" 2>/dev/null && mv "$_f.tmp" "$_f"
}

# --- iptables helpers ---
masquerade_present() {
  iptables -t nat -C POSTROUTING -s "$LAN_NET" -o "$WAN_IF" -j MASQUERADE 2>/dev/null
}

ensure_forwarding() {
  echo 1 > /proc/sys/net/ipv4/ip_forward 2>/dev/null
  iptables -t nat -C POSTROUTING -s "$LAN_NET" -o "$WAN_IF" -j MASQUERADE 2>/dev/null || \
    iptables -t nat -A POSTROUTING -s "$LAN_NET" -o "$WAN_IF" -j MASQUERADE 2>/dev/null
  iptables -C FORWARD -i "$AP_IF" -o "$WAN_IF" -j ACCEPT 2>/dev/null || \
    iptables -I FORWARD 1 -i "$AP_IF" -o "$WAN_IF" -j ACCEPT 2>/dev/null
  iptables -C FORWARD -i "$WAN_IF" -o "$AP_IF" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || \
    iptables -I FORWARD 1 -i "$WAN_IF" -o "$AP_IF" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null
}

ensure_rules() {
  ip route add default via "$GATEWAY" dev "$WAN_IF" table "$WAN_TABLE" 2>/dev/null
  ip route add default via "$GATEWAY" dev "$WAN_IF" table main 2>/dev/null
  # Remove only our own legacy rules; never touch Android's UID rules.
  ip rule del priority 500 2>/dev/null
  ip rule del from "$LAN_NET" lookup 1027 priority 5000 2>/dev/null
  if [ "$(ip rule 2>/dev/null | grep -c "^$RULE_PRI_LAN:")" -ne 1 ]; then
    while ip rule del priority "$RULE_PRI_LAN" 2>/dev/null; do :; done
    ip rule add to "$LAN_NET" lookup main priority "$RULE_PRI_LAN" 2>/dev/null
  fi
  if [ "$(ip rule 2>/dev/null | grep -c "^$RULE_PRI_WAN:")" -ne 1 ]; then
    while ip rule del priority "$RULE_PRI_WAN" 2>/dev/null; do :; done
    ip rule add from "$LAN_NET" lookup "$WAN_TABLE" priority "$RULE_PRI_WAN" 2>/dev/null
  fi
}

write_runtime_env() {
  {
    echo "WAN_IF='$WAN_IF'"
    echo "AP_IF='$AP_IF'"
    echo "GATEWAY='$GATEWAY'"
    echo "DNS_SERVER='$DNS_SERVER'"
    echo "DNS_UPSTREAM='${DNS_UPSTREAM:-}'"
    echo "WAN_TABLE='$WAN_TABLE'"
    echo "HOSTAPD_BIN_RESOLVED='$HOSTAPD_BIN_RESOLVED'"
    echo "BUSYBOX_BIN_RESOLVED='$BUSYBOX_BIN_RESOLVED'"
    echo "ADBLOCK_BIN_RESOLVED='${ADBLOCK_BIN_RESOLVED:-}'"
  } > "$ROUTER_DIR/runtime.env"
}

restore_adb() {
  [ "$AUTO_ADB" = 1 ] || return 0
  setprop service.adb.tcp.port "$ADB_PORT" 2>/dev/null
  start adbd 2>/dev/null || { stop adbd 2>/dev/null; sleep 1; start adbd 2>/dev/null; }
}
