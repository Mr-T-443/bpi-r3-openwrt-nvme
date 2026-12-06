#!/bin/sh
# Configure BSNL FTTH 100/100 EPON Bridge (Dual-Stack IPv4 + IPv6 PPPoE) + Low-Latency SQM CAKE
# Usage: bpi-r3-bsnl-sqm.sh <wan_phys_dev> <pppoe_user> <pppoe_pass> [vlan_id]
# Example (WAN on SFP1, no VLAN):   bpi-r3-bsnl-sqm.sh sfp1 youruser@ftth.bsnl.in yourpass
# Example (WAN on wan, VLAN 128):   bpi-r3-bsnl-sqm.sh wan youruser@ftth.bsnl.in yourpass 128

set -e
DEV="${1:?Usage: $0 <wan_dev e.g. sfp1|wan> <pppoe_user> <pppoe_pass> [vlan_id]}"
USER="${2:?Missing PPPoE username}"
PASS="${3:?Missing PPPoE password}"
VLAN="${4:-}"

WAN_DEV="$DEV"
[ -n "$VLAN" ] && WAN_DEV="${DEV}.${VLAN}"

echo "Configuring Dual-Stack IPv4 + IPv6 PPPoE WAN on ${WAN_DEV}..."
uci set network.wan.device="${WAN_DEV}"
uci set network.wan.proto='pppoe'
uci set network.wan.username="${USER}"
uci set network.wan.password="${PASS}"
uci set network.wan.mtu='1492'
uci set network.wan.ipv6='auto'
uci set network.wan.keepalive='5 10'
uci set network.wan.peerdns='0'
uci set network.globals.packet_steering='1'

# Full IPv6 DHCPv6-PD on top of PPPoE (@wan)
uci set network.wan6=interface
uci set network.wan6.device='@wan'
uci set network.wan6.proto='dhcpv6'
uci set network.wan6.reqaddress='try'
uci set network.wan6.reqprefix='auto'
uci set network.wan6.peerdns='0'

# LAN IPv6 prefix assignment (serves SLAAC + DHCPv6 to all 7 users, 3 APs, 2 PCs, ESP IoT)
uci set network.lan.ip6assign='60'
uci commit network

# Full LAN IPv6 RA + DHCPv6 + NTP Option 42/56
uci set dhcp.lan.ra='server'
uci set dhcp.lan.dhcpv6='server'
uci set dhcp.lan.ra_default='1'
uci set dhcp.lan.ra_slaac='1'
uci -q delete dhcp.lan.ra_flags
uci add_list dhcp.lan.ra_flags='managed-config'
uci add_list dhcp.lan.ra_flags='other-config'
uci commit dhcp

# Enable MSS clamping on WAN zone (essential for BSNL PPPoE IPv4+IPv6); keep flow offloading OFF for CAKE
uci set firewall.@defaults[0].flow_offloading='0'
uci set firewall.@defaults[0].flow_offloading_hw='0'
WAN_ZONE=$(uci show firewall | awk -F. '/\.name='\''wan'\''/{print $2; exit}')
if [ -n "$WAN_ZONE" ]; then
	uci set "firewall.${WAN_ZONE}.mtu_fix=1"
fi
uci commit firewall

# Configure SQM CAKE diffserv4 for 100/100 Mbps BSNL FTTH
# (95000/95000 kbit/s starting point; tune with Waveform Bufferbloat test)
echo "Configuring SQM CAKE diffserv4 on pppoe-wan..."
uci set sqm.eth1=queue
uci set sqm.eth1.enabled='1'
uci set sqm.eth1.interface='pppoe-wan'
uci set sqm.eth1.download='95000'
uci set sqm.eth1.upload='95000'
uci set sqm.eth1.qdisc='cake'
uci set sqm.eth1.script='layer_cake.qos'
uci set sqm.eth1.linklayer='ethernet'
uci set sqm.eth1.overhead='34'
uci set sqm.eth1.qdisc_advanced='1'
uci set sqm.eth1.squash_dscp='0'
uci set sqm.eth1.squash_ingress='0'
uci set sqm.eth1.ingress_ecn='ECN'
uci set sqm.eth1.egress_ecn='NOECN'
uci set sqm.eth1.qdisc_really_really_advanced='1'
uci set sqm.eth1.iqdisc_opts='nat dual-dsthost ingress mpu 64'
uci set sqm.eth1.eqdisc_opts='nat dual-srchost ack-filter mpu 64'
uci commit sqm

/etc/init.d/network reload
/etc/init.d/dnsmasq reload
/etc/init.d/odhcpd reload
/etc/init.d/firewall reload
/etc/init.d/sqm enable
/etc/init.d/sqm restart

echo "Done! Verify with:"
echo "  ip -4 addr show pppoe-wan && ip -6 addr show pppoe-wan"
echo "  tc -s qdisc show dev pppoe-wan"
echo "  nft list table inet dscp_qos"
