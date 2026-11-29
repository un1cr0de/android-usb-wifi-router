#!/system/bin/sh
# Detect device-specific values and render hostapd/udhcpd configs.
SD=$(cd "$(dirname "$0")" && pwd)
. "$SD/lib.sh"
require_root
load_config

ensure_wan || { log "generate: no WAN interface with carrier found"; exit 1; }
ensure_ap_if || { log "generate: no AP interface (swlan0) available"; exit 1; }

_g=$(detect_gateway)
[ -n "$_g" ] || { log "generate: cannot detect gateway; set GATEWAY in config.env"; exit 1; }
GATEWAY="$_g"
DNS_SERVER=$(detect_dns)
[ -n "$DNS_SERVER" ] || DNS_SERVER="$GATEWAY"
DNS_UPSTREAM="$DNS_SERVER"
if [ "$ADBLOCK_ENABLED" = 1 ]; then
  # Clients get the local sinkhole; AdGuard forwards to the real upstream.
  DNS_SERVER="$LAN_IP"
  [ "$ADBLOCK_UPSTREAM" = auto ] || DNS_UPSTREAM="$ADBLOCK_UPSTREAM"
  ADBLOCK_BIN_RESOLVED=$(adguard_bin)
  [ -n "$ADBLOCK_BIN_RESOLVED" ] || \
    log "generate: AdGuard Home binary not found; install it or set ADBLOCK_BIN"
fi
WAN_TABLE=$(detect_table)
HOSTAPD_BIN_RESOLVED=$(find_hostapd)
BUSYBOX_BIN_RESOLVED=$(find_busybox)
[ -n "$HOSTAPD_BIN_RESOLVED" ] || { log "generate: no hostapd binary found"; exit 1; }
[ -n "$BUSYBOX_BIN_RESOLVED" ] || { log "generate: busybox with udhcpd not found"; exit 1; }

write_runtime_env

SSID_HEX=$(printf '%s' "$SSID" | od -An -tx1 | tr -d ' \n')
MAX_STA=10
if [ "$BAND" = 5 ]; then
  HW_MODE_LINE="hw_mode=a"
  VHT_LINE="ieee80211ac=1"
  if [ -n "$CHANNEL" ] && [ "$CHANNEL" != 0 ]; then
    CHANNEL_LINE="channel=$CHANNEL"
  else
    CHANNEL_LINE=""
  fi
  if [ -n "$FREQUENCY" ]; then
    FREQ_LINE="freqlist=$FREQUENCY-$FREQUENCY"
  else
    FREQ_LINE=""
  fi
else
  HW_MODE_LINE="hw_mode=g"
  VHT_LINE=""
  CHANNEL_LINE="channel=$CHANNEL"
  FREQ_LINE=""
fi

TPL_DIR="$SD/../templates"
cp "$TPL_DIR/hostapd.conf.tpl" "$ROUTER_DIR/hostapd.conf"
replace_token "$ROUTER_DIR/hostapd.conf" "@AP_IF@" "$AP_IF"
replace_token "$ROUTER_DIR/hostapd.conf" "@HOSTAPD_CTRL@" "$HOSTAPD_CTRL"
replace_token "$ROUTER_DIR/hostapd.conf" "@SSID_HEX@" "$SSID_HEX"
replace_token "$ROUTER_DIR/hostapd.conf" "@HW_MODE_LINE@" "$HW_MODE_LINE"
replace_token "$ROUTER_DIR/hostapd.conf" "@CHANNEL_LINE@" "$CHANNEL_LINE"
replace_token "$ROUTER_DIR/hostapd.conf" "@FREQ_LINE@" "$FREQ_LINE"
replace_token "$ROUTER_DIR/hostapd.conf" "@VHT_LINE@" "$VHT_LINE"
replace_token "$ROUTER_DIR/hostapd.conf" "@COUNTRY@" "$COUNTRY"
replace_token "$ROUTER_DIR/hostapd.conf" "@PASSWORD@" "$PASSWORD"
replace_token "$ROUTER_DIR/hostapd.conf" "@MAX_STA@" "$MAX_STA"

cp "$TPL_DIR/udhcpd.conf.tpl" "$ROUTER_DIR/udhcpd.conf"
replace_token "$ROUTER_DIR/udhcpd.conf" "@DHCP_START@" "$DHCP_START"
replace_token "$ROUTER_DIR/udhcpd.conf" "@DHCP_END@" "$DHCP_END"
replace_token "$ROUTER_DIR/udhcpd.conf" "@AP_IF@" "$AP_IF"
replace_token "$ROUTER_DIR/udhcpd.conf" "@LAN_IP@" "$LAN_IP"
replace_token "$ROUTER_DIR/udhcpd.conf" "@DNS_SERVER@" "$DNS_SERVER"
replace_token "$ROUTER_DIR/udhcpd.conf" "@LAN_MASK@" "$LAN_MASK"
replace_token "$ROUTER_DIR/udhcpd.conf" "@LEASE_TIME@" "$LEASE_TIME"
replace_token "$ROUTER_DIR/udhcpd.conf" "@PID_DIR@" "$PID_DIR"

if [ "$ADBLOCK_ENABLED" = 1 ]; then
  mkdir -p "$ADBLOCK_DIR/work" 2>/dev/null
  chmod 700 "$ADBLOCK_DIR/work" 2>/dev/null
  case "$ADBLOCK_PROFILE" in
    basic) _agh_tpl=adguard-basic.yaml.tpl ;;
    *)     _agh_tpl=adguard-heavy.yaml.tpl ;;
  esac
  cp "$TPL_DIR/$_agh_tpl" "$ADBLOCK_DIR/AdGuardHome.yaml" || exit 1
  replace_token "$ADBLOCK_DIR/AdGuardHome.yaml" "@ADBLOCK_WEB@" "$ADBLOCK_WEB"
  replace_token "$ADBLOCK_DIR/AdGuardHome.yaml" "@LAN_IP@" "$LAN_IP"
  replace_token "$ADBLOCK_DIR/AdGuardHome.yaml" "@DNS_UPSTREAM@" "$DNS_UPSTREAM"
  replace_token "$ADBLOCK_DIR/AdGuardHome.yaml" "@ADBLOCK_PASSWORD_HASH@" "$ADBLOCK_PASSWORD_HASH"
  replace_token "$ADBLOCK_DIR/AdGuardHome.yaml" "@ADBLOCK_DIR@" "$ADBLOCK_DIR"
  chmod 600 "$ADBLOCK_DIR/AdGuardHome.yaml" 2>/dev/null
fi

[ -f "$PID_DIR/udhcpd.leases" ] || : > "$PID_DIR/udhcpd.leases"
log "config: WAN=$WAN_IF AP=$AP_IF TABLE=$WAN_TABLE GW=$GATEWAY DNS=$DNS_SERVER UPSTREAM=$DNS_UPSTREAM"
echo "generated configs for WAN=$WAN_IF AP=$AP_IF GW=$GATEWAY DNS=$DNS_SERVER"
