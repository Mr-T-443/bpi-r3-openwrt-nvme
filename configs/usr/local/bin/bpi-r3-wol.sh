#!/bin/sh
# Banana Pi BPI-R3 — Wake-on-LAN (WoL) Helper Utility
# Usage:
#   bpi-r3-wol.sh list                   # List saved WoL targets + known LAN DHCP/ARP devices
#   bpi-r3-wol.sh wake <name|MAC>        # Send WoL magic packet on br-lan
#   bpi-r3-wol.sh add <name> <MAC>       # Save a persistent WoL target (also visible in LuCI)

set -eu

IFACE=$(uci -q get etherwake.setup.interface || echo "br-lan")
[ -z "$IFACE" ] && IFACE="br-lan"

is_mac() {
	echo "$1" | grep -qiE '^([0-9a-f]{2}:){5}[0-9a-f]{2}$'
}

cmd_list() {
	echo "=== Saved Wake-on-LAN Targets (/etc/config/etherwake) ==="
	uci show etherwake 2>/dev/null | grep -E "=\s*target|\.name=|\.mac=" || echo "  (none saved yet)"
	echo ""
	echo "=== Active DHCP Leases (/tmp/dhcp.leases) ==="
	if [ -s /tmp/dhcp.leases ]; then
		awk '{printf "  %-18s %-16s %s\n", $2, $3, $4}' /tmp/dhcp.leases
	else
		echo "  (no active DHCP leases)"
	fi
	echo ""
	echo "=== LAN Neighbor Table (${IFACE}) ==="
	ip -4 neigh show dev "$IFACE" | awk '{for(i=1;i<=NF;i++) if($i=="lladdr") mac=$(i+1); printf "  %-18s %-16s (%s)\n", (mac?mac:"(incomplete)"), $1, $NF; mac=""}'
}

cmd_add() {
	NAME="${1:?Specify target name, e.g. gamingpc}"
	MAC="${2:?Specify MAC address, e.g. AA:BB:CC:DD:EE:FF}"
	is_mac "$MAC" || { echo "ERROR: Invalid MAC format '$MAC' (expected AA:BB:CC:DD:EE:FF)"; exit 1; }
	SEC=$(uci add etherwake target)
	uci set "etherwake.${SEC}.name=${NAME}"
	uci set "etherwake.${SEC}.mac=${MAC}"
	uci set "etherwake.${SEC}.wakeonboot=off"
	uci commit etherwake
	echo "Saved WoL target '${NAME}' (${MAC}) on ${IFACE}."
}

cmd_wake() {
	ARG="${1:?Specify saved target name, hostname, or MAC address}"
	MAC=""
	if is_mac "$ARG"; then
		MAC="$ARG"
	else
		# 1. Check saved etherwake targets
		for sec in $(uci show etherwake 2>/dev/null | awk -F. '/=target$/{print $2}' | cut -d= -f1); do
			TNAME=$(uci -q get "etherwake.${sec}.name" || true)
			if [ "$TNAME" = "$ARG" ]; then
				MAC=$(uci -q get "etherwake.${sec}.mac" || true)
				break
			fi
		done
		# 2. Fallback to DHCP lease hostname
		if [ -z "$MAC" ] && [ -s /tmp/dhcp.leases ]; then
			MAC=$(awk -v h="$ARG" 'tolower($4)==tolower(h){print $2; exit}' /tmp/dhcp.leases)
		fi
	fi
	[ -n "$MAC" ] || { echo "ERROR: Could not resolve '$ARG' to a MAC address. Run '$0 list'."; exit 1; }
	etherwake -b -i "$IFACE" "$MAC"
	echo "Sent Wake-on-LAN magic packet to ${ARG} (${MAC}) via ${IFACE}."
}

case "${1:-list}" in
	list) cmd_list ;;
	add)  shift; cmd_add "$@" ;;
	wake) shift; cmd_wake "$@" ;;
	*)    echo "Usage: $0 <list | add <name> <MAC> | wake <name|MAC>>"; exit 1 ;;
esac
