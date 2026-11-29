start @DHCP_START@
end @DHCP_END@
interface @AP_IF@
opt router @LAN_IP@
opt dns @DNS_SERVER@
opt subnet @LAN_MASK@
opt lease @LEASE_TIME@
lease_file @PID_DIR@/udhcpd.leases
pidfile @PID_DIR@/udhcpd.pid
