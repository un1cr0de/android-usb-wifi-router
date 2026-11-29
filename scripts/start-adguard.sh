#!/system/bin/sh
# Single-instance detached launcher for the optional AdGuard Home DNS sinkhole.
# Safe to call from router.sh, watchdog.sh, install.sh, or by hand.
SD=$(cd "$(dirname "$0")" && pwd)
. "$SD/lib.sh"
require_root
load_config
[ "$ADBLOCK_ENABLED" = 1 ] || exit 0
[ -f "$ROUTER_DIR/runtime.env" ] && . "$ROUTER_DIR/runtime.env"

PIDF="$PID_DIR/adguard.pid"
LOGF="$PID_DIR/adguard.log"
DNSIP="${LAN_IP:-192.168.43.1}"
BIN="$ADBLOCK_BIN_RESOLVED"
[ -n "$BIN" ] || BIN=$(adguard_bin)

if [ -z "$BIN" ] || [ ! -x "$BIN" ]; then
  echo "AdGuard Home binary missing; run install.sh or set ADBLOCK_BIN" >&2
  exit 1
fi
if [ ! -f "$ADBLOCK_DIR/AdGuardHome.yaml" ]; then
  echo "AdGuard Home config missing; run router.sh once to generate it" >&2
  exit 1
fi

wait_dns() {
  _i=0
  while [ "$_i" -lt 12 ]; do
    ss -ulnp 2>/dev/null | grep -q "$DNSIP:53" && return 0
    sleep 1
    _i=$((_i + 1))
  done
  return 1
}

_p=$(pidof AdGuardHome 2>/dev/null | awk '{print $1}')
if [ -n "$_p" ]; then
  echo "$_p" > "$PIDF"
  echo "adguard already running (pid $_p)"
  wait_dns || echo "warning: adguard DNS is not listening yet"
  exit 0
fi

if [ -f "$PIDF" ]; then
  _p=$(cat "$PIDF" 2>/dev/null)
  if [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null; then
    echo "adguard already running (pid $_p)"
    wait_dns || echo "warning: adguard DNS is not listening yet"
    exit 0
  fi
fi
rm -f "$PIDF" 2>/dev/null

mkdir -p "$ADBLOCK_DIR/work" 2>/dev/null
chmod 700 "$ADBLOCK_DIR/work" 2>/dev/null

setsid nohup /system/bin/env SSL_CERT_DIR=/system/etc/security/cacerts \
  "$BIN" \
  -c "$ADBLOCK_DIR/AdGuardHome.yaml" \
  -w "$ADBLOCK_DIR/work" \
  --web-addr "$ADBLOCK_WEB" \
  --no-check-update \
  >>"$LOGF" 2>&1 </dev/null &

_i=0
while [ "$_i" -lt 12 ]; do
  _p=$(pidof AdGuardHome 2>/dev/null | awk '{print $1}')
  [ -n "$_p" ] && break
  sleep 1
  _i=$((_i + 1))
done

if [ -n "$_p" ]; then
  echo "$_p" > "$PIDF"
  wait_dns || { echo "adguard started but DNS is not listening; see $LOGF" >&2; exit 1; }
  echo "adguard launched (pid $_p)"
else
  echo "adguard launch failed; see $LOGF" >&2
  exit 1
fi
