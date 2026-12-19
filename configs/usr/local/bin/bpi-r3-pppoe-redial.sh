#!/bin/sh
# Daily 6:00 AM BSNL FTTH PPPoE + IPv6 clean redial
# Automatically skips if WAN is not configured as PPPoE yet.
PROTO=$(uci -q get network.wan.proto || echo "")
if [ "$PROTO" != "pppoe" ]; then
	logger -t bpi-r3-cron "Skipping 6:00 AM PPPoE redial (network.wan.proto=${PROTO:-unset}, not pppoe)"
	exit 0
fi
logger -t bpi-r3-cron "Starting scheduled 6:00 AM PPPoE (IPv4+IPv6) redial"
ubus call network.interface.wan_6 down 2>/dev/null || true
ubus call network.interface.wan6 down 2>/dev/null || true
ubus call network.interface.wan down 2>/dev/null || true
sleep 5
ubus call network.interface.wan up 2>/dev/null || /sbin/ifup wan
sleep 5
ubus call network.interface.wan_6 up 2>/dev/null || true
ubus call network.interface.wan6 up 2>/dev/null || true
sleep 5
chronyc -n onoffline >/dev/null 2>&1 || true
logger -t bpi-r3-cron "Scheduled PPPoE redial completed"
