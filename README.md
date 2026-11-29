# Android USB Ethernet → Wi‑Fi Router

Turn a rooted Android phone with a USB Ethernet adapter into a sempre-on router:

- **WAN:** USB Ethernet (`eth0`, `usb0`, …) gets its address by DHCP from the modem/upstream router.
- **LAN:** a virtual AP interface (`swlan0` on many Samsung devices) hosts a standalone `hostapd` AP.
- **Clients:** receive `192.168.43.x` from `udhcpd`, with gateway `.1` and DNS from the upstream modem.
- **Survival:** a Magisk boot hook starts everything; a single detached watchdog repairs hostapd, DHCP, the LAN address, NAT, routes and the USB host port.

No `/system`, `/vendor` or `/boot` writes. No flashing, wiping or partition changes.

## Requirements

This is "universal" in the sense that **device-specific values are detected or configured**, not hard-coded. It still needs these building blocks:

| Requirement | Notes |
|---|---|
| Root (Magisk recommended) | Scripts run as `uid=0`. |
| USB Ethernet adapter with kernel driver | Tested with Realtek `r8152`. `eth0`/`usb0`/`enx*` are auto-detected. |
| `hostapd` binary | Looks in `/vendor/bin/hw/hostapd`, `/vendor/bin/hostapd`, `/system/bin/hostapd`. Some ROMs omit it — install one first. |
| `busybox` with `udhcpd` | Magisk busybox works. `dnsmasq` is intentionally not used. |
| `cmd wifi start-softap` | Used only to create the virtual AP interface. The framework may fail to finish 5 GHz; the interface usually survives and is then driven by our `hostapd`. |
| `iptables` + `ip` | Present on standard Android. |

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
| `WAN_IF` | `auto` or an explicit interface (`eth0`). |
| `AP_IF` | `auto` (uses `swlan0` if present/created). |
| `GATEWAY`, `WAN_TABLE` | `auto` reads DHCP/Android properties; override if detection fails. |
| `LAN_IP`, `LAN_NET`, `LAN_MASK` | LAN gateway and subnet. |
| `DHCP_START`, `DHCP_END`, `LEASE_TIME` | DHCP pool and lease time. |
| `DNS_MODE`, `CUSTOM_DNS` | `upstream` hands out the modem gateway; `custom` uses your DNS. |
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
scripts/rollback.sh       undo runtime changes
templates/                hostapd/udhcpd config templates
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
cut -d ' ' -f4,6 /proc/\$p/stat
"'
```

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

## Limitations

- Requires `hostapd`; availability and 5 GHz regulatory behavior vary by ROM.
- USB host stability depends on hardware/power; the watchdog can only restart the
  host mode, not reseat a loose cable.
- Vendors that do not expose a softap-created virtual interface need a different
  AP interface strategy (set `AP_IF` and provide that interface yourself).

## License

MIT — see [LICENSE](LICENSE).
