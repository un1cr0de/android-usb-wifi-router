#!/system/bin/sh
# BusyBox udhcpc bound script for the WAN interface.
# Called only after the interface has link but no IPv4 address. It configures
# the lease without touching the STA, LAN, or any system/vendor partition.
[ -n "$interface" ] || interface="$1"
[ -n "$ip" ] || exit 0

ip link set "$interface" up 2>/dev/null
ip addr flush dev "$interface" 2>/dev/null
ip addr add "$ip/$subnet" dev "$interface" 2>/dev/null
if [ -n "$router" ]; then
  ip route add default via "$router" dev "$interface" 2>/dev/null
fi
exit 0
