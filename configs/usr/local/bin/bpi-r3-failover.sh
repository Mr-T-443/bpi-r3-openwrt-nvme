#!/bin/sh
# Banana Pi BPI-R3 — Automatic Upstream Failover to ont-nokia USB Tether (192.168.1.254)
# Usage: /usr/local/bin/bpi-r3-failover.sh {on|off|status}
set -eu

BACKUP_GW="192.168.1.254"
LAN_DEV="br-lan"
STATE="/tmp/bpi-r3-failover.state"
METRIC="5"

is_on() {
	ip route show default 2>/dev/null | grep -q "via ${BACKUP_GW} dev ${LAN_DEV}"
}

cmd_on() {
	if ! ping -c 1 -W 2 "$BACKUP_GW" >/dev/null 2>&1; then
		echo "ERROR: ${BACKUP_GW} (ont-nokia) unreachable — aborting failover." >&2
		logger -t bpi-r3-failover "ABORT: ${BACKUP_GW} unreachable"
		exit 1
	fi

	# Disable ICMP redirects on br-lan so LAN client traffic stays symmetric through bpir3
	sysctl -w net.ipv4.conf.all.send_redirects=0 >/dev/null 2>&1 || true
	sysctl -w net.ipv4.conf."${LAN_DEV}".send_redirects=0 >/dev/null 2>&1 || true

	# Demote any metric-0 default route (e.g. pppoe-wan) to metric 10 so failover metric 5 wins
	while read -r line; do
		case "$line" in
			""|*"via ${BACKUP_GW} dev ${LAN_DEV}"*|*" metric "*) continue ;;
		esac
		set -- $line
		if [ "${2:-}" = "via" ] && [ "${4:-}" = "dev" ]; then
			ip route replace default via "$3" dev "$5" metric 10 2>/dev/null || true
			ip route del default via "$3" dev "$5" metric 0 2>/dev/null || true
		fi
	done <<EOF
$(ip -4 route show default 2>/dev/null || true)
EOF

	# Add higher-priority default route via ont-nokia (keeps pppoe-wan intact underneath)
	ip route replace default via "$BACKUP_GW" dev "$LAN_DEV" metric "$METRIC"
	ip route flush cache 2>/dev/null || true
	echo "on" > "$STATE"
	logger -t bpi-r3-failover "ENABLED failover via ${BACKUP_GW} (${LAN_DEV}, metric ${METRIC})"

	if ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1 || { sleep 1; ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1; }; then
		echo "FAILOVER ON: whole-house internet routed via ont-nokia (${BACKUP_GW}) — 1.1.1.1 OK"
	else
		echo "WARNING: failover route active via ${BACKUP_GW}, but 1.1.1.1 ping timed out." >&2
	fi
}

cmd_off() {
	ip route del default via "$BACKUP_GW" dev "$LAN_DEV" metric "$METRIC" 2>/dev/null || true
	ip route del default via "$BACKUP_GW" dev "$LAN_DEV" metric 0 2>/dev/null || true
	ip route flush cache 2>/dev/null || true

	sysctl -w net.ipv4.conf.all.send_redirects=1 >/dev/null 2>&1 || true
	sysctl -w net.ipv4.conf."${LAN_DEV}".send_redirects=1 >/dev/null 2>&1 || true
	rm -f "$STATE"
	logger -t bpi-r3-failover "DISABLED failover — restored normal BSNL PPPoE default route"
	echo "FAILOVER OFF: restored default BSNL PPPoE routing."
	ip route show default 2>/dev/null || true
}

cmd_status() {
	if is_on; then
		echo "Mode    : FAILOVER ON (via ont-nokia ${BACKUP_GW})"
	else
		echo "Mode    : NORMAL (BSNL PPPoE)"
	fi
	echo "Default : $(ip route show default 2>/dev/null | tr '\n' ' ')"
	if ping -c 1 -W 2 1.1.1.1 >/dev/null 2>&1; then
		echo "1.1.1.1 : REACHABLE"
	else
		echo "1.1.1.1 : UNREACHABLE"
	fi
}

case "${1:-status}" in
	on)     cmd_on ;;
	off)    cmd_off ;;
	status) cmd_status ;;
	*)
		echo "Usage: $0 {on|off|status}" >&2
		exit 1
		;;
esac
