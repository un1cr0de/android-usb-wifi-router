#!/system/bin/sh
# On-device installer. Run as root:  sh install.sh [--no-start]
SD=$(cd "$(dirname "$0")" && pwd)
REPO="$SD/.."
. "$REPO/scripts/lib.sh"
require_root
load_config

DATE=$(date +%Y%m%d)
ROUTER_DIR="${ROUTER_DIR:-/data/adb/router}"
MODDIR="/data/adb/modules/$MODULE_ID"

echo "Installing USB WiFi Router to $ROUTER_DIR and $MODDIR"

mkdir -p "$ROUTER_DIR/templates" "$MODDIR" || exit 1

# Preserve user configuration and any existing boot service.
for f in "$ROUTER_DIR/config.env" "$MODDIR/service.sh"; do
  [ -f "$f" ] && cp -a "$f" "$f.bak.$DATE"
done
[ -f "$ROUTER_DIR/config.env" ] || cp "$REPO/config.env.example" "$ROUTER_DIR/config.env"

# Runtime scripts and templates.
for f in lib.sh generate-configs.sh router.sh watchdog.sh start-watchdog.sh start-adguard.sh udhcpc-wan.sh rollback.sh; do
  cp "$REPO/scripts/$f" "$ROUTER_DIR/$f" || exit 1
done
for f in hostapd.conf.tpl udhcpd.conf.tpl adguard-heavy.yaml.tpl adguard-basic.yaml.tpl; do
  cp "$REPO/templates/$f" "$ROUTER_DIR/templates/$f" || exit 1
done
chmod 755 "$ROUTER_DIR"/*.sh "$MODDIR/service.sh" 2>/dev/null
chmod 644 "$ROUTER_DIR"/config.env "$ROUTER_DIR"/templates/* 2>/dev/null

if [ "$ADBLOCK_ENABLED" = 1 ]; then
  mkdir -p "$ADBLOCK_DIR/work" 2>/dev/null
  chmod 700 "$ADBLOCK_DIR/work" 2>/dev/null
  [ -f "$ADBLOCK_DIR/AdGuardHome.yaml" ] && \
    cp -a "$ADBLOCK_DIR/AdGuardHome.yaml" "$ADBLOCK_DIR/AdGuardHome.yaml.bak.$DATE"

  ADBLOCK_BIN_RESOLVED=$(adguard_bin)
  if [ -z "$ADBLOCK_BIN_RESOLVED" ]; then
    _bb=$(find_busybox)
    [ -n "$_bb" ] || { echo "ERROR: busybox with wget is required for AdGuard Home" >&2; exit 1; }
    _url=$(adguard_download_url)
    _arch=$(adguard_arch)
    _tmp="/data/local/tmp/AdGuardHome-$_arch.tar.gz"
    echo "Downloading AdGuard Home ($_arch) from $_url"
    /system/bin/env SSL_CERT_DIR=/system/etc/security/cacerts \
      "$_bb" wget -O "$_tmp" "$_url" || exit 1
    rm -rf "$ADBLOCK_DIR/.extract" 2>/dev/null
    mkdir -p "$ADBLOCK_DIR/.extract" 2>/dev/null
    "$_bb" tar -xzf "$_tmp" -C "$ADBLOCK_DIR/.extract" || exit 1
    cp "$ADBLOCK_DIR/.extract/AdGuardHome/AdGuardHome" "$ADBLOCK_DIR/AdGuardHome" || exit 1
    chmod 755 "$ADBLOCK_DIR/AdGuardHome"
    rm -rf "$ADBLOCK_DIR/.extract" "$_tmp" 2>/dev/null
  fi
fi

# Magisk module boot hook.
cp "$REPO/magisk/module.prop" "$MODDIR/module.prop" || exit 1
cp "$REPO/magisk/service.sh" "$MODDIR/service.sh" || exit 1
chmod 755 "$MODDIR/service.sh"

log "installed from $REPO (backup suffix .bak.$DATE)"

if [ "$1" != "--no-start" ]; then
  echo "Starting router..."
  "$ROUTER_DIR/router.sh"
  "$ROUTER_DIR/start-watchdog.sh"
fi

echo "Installed. Edit $ROUTER_DIR/config.env to change SSID/channel/interfaces."
echo "Rollback: sh $ROUTER_DIR/rollback.sh"
