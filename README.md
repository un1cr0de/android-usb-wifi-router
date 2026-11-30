# Android USB Ethernet → Wi‑Fi Router

Turn a rooted Android phone with a USB Ethernet adapter into a sempre-on router:

- **WAN:** USB Ethernet (`eth0`, `usb0`, …) gets its address by DHCP from the modem/upstream router. If the adapter physically disappears after a reboot, AP clients fall back to the existing `wlan0` STA through NAT; the STA address and adb-over-Wi-Fi stay untouched.
- **LAN:** a virtual AP interface (`swlan0` on many Samsung devices) hosts a standalone `hostapd` AP.
- **Clients:** receive `192.168.43.x` from `udhcpd`, with gateway `.1` and DNS from the local sinkhole (or the upstream modem when disabled).
- **DNS ad blocking:** optional AdGuard Home arm64 binary on `LAN_IP:53`, with AdGuard DNS filter + HaGeZi PRO++ and TIF Mini lists. All AP-client port-53 traffic is DNATed to it, even if a client still has an old DNS lease.
- **Survival:** a Magisk boot hook starts everything; a single detached watchdog repairs hostapd, DHCP, AdGuard Home, the LAN address, NAT, routes and the USB host port. If USB Ethernet reappears without an IPv4 lease, the watchdog runs BusyBox `udhcpc` to recover it.

No `/system`, `/vendor` or `/boot` writes. No flashing, wiping or partition changes.

## Requirements

This is "universal" in the sense that **device-specific values are detected or configured**, not hard-coded. It still needs these building blocks:

| Requirement | Notes |
|---|---|
| Root (Magisk recommended) | Scripts run as `uid=0`. |
| USB Ethernet adapter with kernel driver | Tested with Realtek `r8152`. `eth0`/`usb0`/`enx*` are auto-detected. A working `wlan0` STA can serve as `FALLBACK_WAN` when the adapter is absent. |
| `hostapd` binary | Looks in `/vendor/bin/hw/hostapd`, `/vendor/bin/hostapd`, `/system/bin/hostapd`. Some ROMs omit it — install one first. |
| `busybox` with `udhcpd` | Magisk busybox works. `dnsmasq` is intentionally not used. |
| `cmd wifi start-softap` | Used only to create the virtual AP interface. The framework may fail to finish 5 GHz; the interface usually survives and is then driven by our `hostapd`. |
| `iptables` + `ip` | Present on standard Android. `DNAT` target must be available for ad blocking. |
| AdGuard Home binary (optional) | `install.sh` downloads the matching arm64/armv7/amd64/386 release into `/data/adb/router/adguard` when `ADBLOCK_ENABLED=1`. The heavy profile needs roughly 200–250 MB RAM free. |

> The Android framework softap often cannot start 5 GHz (`Failed to set country code`). That is why this project drives `swlan0` with its own `hostapd` instead.

## Install

### From a PC (Windows PowerShell, adb already working)

```powershell
.\pc-install.ps1 -Target 192.168.18.225:5555
```

This pushes the repo to `/data/local/tmp/android-usb-wifi-router` and runs `install.sh` as root.

### On the device

```sh
adb push . /data/local/tmp/android-usb-wifi-router
adb shell 'su -c "sh /data/local/tmp/android-usb-wifi-router/install.sh"'
```

Add `--no-start` to install without starting. The module boot hook lives at
`/data/adb/modules/usb_wifi_router/service.sh`.

## Configure

Edit `/data/adb/router/config.env` (copied from `config.env.example` on first install), then run:

```sh
adb shell 'su -c "sh /data/adb/router/router.sh"'
```

Common options:

| Key | Meaning |
|---|---|
| `SSID`, `PASSWORD` | AP identity. Defaults: `SAP5Ghz` / `valkyrie`. |
| `BAND`, `CHANNEL`, `FREQUENCY`, `COUNTRY` | `5` / `149` / `5745` / `ID` by default. |
| `WAN_IF` | `auto` or an explicit interface (`eth0`). Falls back to `FALLBACK_WAN` when no USB WAN has carrier. |
| `FALLBACK_WAN` | `wlan0` by default; emergency NAT backhaul, or `""` to disable. |
| `AP_IF` | `auto` (uses `swlan0` if present/created). |
| `GATEWAY`, `WAN_TABLE` | `auto` reads DHCP/Android properties; override if detection fails. |
| `LAN_IP`, `LAN_NET`, `LAN_MASK` | LAN gateway and subnet. |
| `DHCP_START`, `DHCP_END`, `LEASE_TIME` | DHCP pool and lease time. |
| `DNS_MODE`, `CUSTOM_DNS` | Upstream DNS behavior when ad blocking is off. |
| `ADBLOCK_ENABLED` | `1` (default in the example) runs AdGuard Home and hands out `LAN_IP` as DNS; `0` disables the whole layer. |
| `ADBLOCK_PROFILE` | `heavy` = HaGeZi PRO++ + TIF Mini; `basic` = AdGuard DNS filter only. |
| `ADBLOCK_VERSION`, `ADBLOCK_ARCH`, `ADBLOCK_BIN` | Release tag, architecture override, or explicit binary path. |
| `ADBLOCK_DIR`, `ADBLOCK_WEB` | Install directory and loopback web UI address (`127.0.0.1:3000`). |
| `ADBLOCK_UPSTREAM` | Real DNS used by AdGuard; `auto` detects the WAN DNS/gateway. |
| `ADBLOCK_PASSWORD_HASH` | bcrypt hash for the web UI admin password. Web UI is loopback-only. |
| `HOSTAPD_BIN`, `BUSYBOX_BIN` | `auto` or explicit paths. |
| `HOSTAPD_DAEMON` | `0` = `nohup -d` (recommended); `1` = `-B` (crashes on some ROMs). |
| `AUTO_ADB`, `ADB_PORT` | Restore adb-over-TCP at boot. |
| `RULE_PRI_LAN`, `RULE_PRI_WAN` | Routing rule priorities (30000 / 30500). LAN destination rule must stay before LAN source rule. |

Resolved values are cached in `/data/adb/router/runtime.env`; generated configs are
`/data/adb/router/hostapd.conf` and `/data/adb/router/udhcpd.conf`.

## Layout

```
config.env.example        user-facing configuration
scripts/lib.sh            detection + shared helpers
scripts/generate-configs.sh  resolves device values, renders configs
scripts/router.sh         main startup
scripts/watchdog.sh       self-healing loop
scripts/start-watchdog.sh single-instance daemonizer
scripts/start-adguard.sh  single-instance DNS sinkhole launcher
scripts/rollback.sh       undo runtime changes
templates/                hostapd/udhcpd/AdGuard config templates
magisk/                   module.prop + boot service.sh
install.sh / uninstall.sh
```

## Verify

```sh
adb shell 'su -c "
ip -br link show swlan0;
pidof hostapd;
cat /data/local/tmp/udhcpd.pid;
ss -ulnp | grep 67;
ip -4 addr show eth0 | grep inet;
ip rule | grep 192.168.43;
iptables -t nat -L POSTROUTING -v -n | grep MASQUERADE;
p=\$(cat /data/local/tmp/watchdog.lock.pid);
cut -d ' ' -f4,6 /proc/\$p/stat;
ss -ulnp | grep 192.168.43.1:53;
iptables -t nat -S PREROUTING | grep DNAT
"'
```

A healthy ad blocker answers filtered domains with `0.0.0.0` and normal domains
with real A records; `/data/adb/router/adguard/work/data/querylog.json` and the
loopback-only web UI at `127.0.0.1:3000` show client queries. Core Instagram
graph endpoints are whitelisted in the bundled templates so heavy lists do not
break login/messaging.

A healthy watchdog shows **PPID `1`**, SID equal to its own PID, and only one
`watchdog.sh` instance.

## Rollback / uninstall

```sh
adb shell 'su -c "sh /data/adb/router/rollback.sh"'
```

`uninstall.sh` additionally disables the boot hook. Existing configs are backed
up with a `.bak.YYYYMMDD` suffix before changes.

## Troubleshooting

- **No `swlan0`:** try toggling Wi‑Fi or rebooting; some ROMs only create it on a
  softap attempt. Set `AP_IF` explicitly if your device names it differently.
- **No WAN:** check `ip -br link` and `dmesg | grep -i r8152`. The watchdog forces
  `/sys/devices/virtual/host_notify/usb_otg/mode=ON` when the USB host port drops.
- **No DHCP to clients:** confirm `ss -ulnp | grep 67` shows `udhcpd`, and check
  `/data/local/tmp/router.log`.
- **Connected but no internet:** verify `ip route get <client-ip>` returns
  `dev swlan0`, and that FORWARD counters increase while the client is active.
- **DNS blocking but slow/failing lookups:** check `ADBLOCK_UPSTREAM`; external
  fallback servers are intentionally empty so a dead WAN cannot cause long
  timeouts. The watchdog restarts AdGuard if `LAN_IP:53` stops listening.
- **Client still queries old DNS:** the PREROUTING DNAT rules should send port 53
  to the sinkhole regardless of the lease. Check their packet counters.

## Limitations

- Requires `hostapd`; availability and 5 GHz regulatory behavior vary by ROM.
- USB host stability depends on hardware/power; the watchdog can only restart the
  host mode, not reseat a loose cable.
- `ADBLOCK_PROFILE=heavy` loads ~425k rules. On very low-RAM devices use `basic`
  or disable ad blocking; full TIF lists are deliberately not bundled.
- Vendors that do not expose a softap-created virtual interface need a different
  AP interface strategy (set `AP_IF` and provide that interface yourself).

## License

MIT — see [LICENSE](LICENSE).
