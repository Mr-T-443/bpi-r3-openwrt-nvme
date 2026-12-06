#!/bin/sh
# Weekly Monday 6:00 AM safe reboot with internet-outage auto-delay
# Prevents rebooting during a fiber/ISP outage (which would lose Chrony-disciplined
# time when no hardware RTC is installed).
# Usage:
#   bpi-r3-safe-reboot.sh           # Normal scheduled run (delays until internet + NTP are up)
#   bpi-r3-safe-reboot.sh --check   # Dry-run check of internet, Chrony NTP & RTC status
#   bpi-r3-safe-reboot.sh --force   # Reboot immediately (still syncs RTC & timestamp)

set -u

LOCKFILE="/var/run/bpi-r3-safe-reboot.lock"
RETRY_INTERVAL=300      # Recheck every 5 minutes during an outage
MAX_WAIT_SECONDS=43200  # Max wait 12 hours; skip this week if outage lasts longer
STABILIZE_SECONDS=60    # Wait 60s after internet returns to avoid flapping links
MODE="${1:-normal}"

internet_is_up() {
	ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1 && return 0
	ping -c 1 -W 3 8.8.8.8 >/dev/null 2>&1 && return 0
	ping -c 1 -W 3 9.9.9.9 >/dev/null 2>&1 && return 0
	ping -6 -c 1 -W 3 2606:4700:4700::1111 >/dev/null 2>&1 && return 0
	return 1
}

chrony_is_synced() {
	command -v chronyc >/dev/null 2>&1 || return 0
	TRACK=$(chronyc tracking 2>/dev/null || true)
	STRATUM=$(echo "$TRACK" | awk '/^Stratum/{print $3}')
	LEAP=$(echo "$TRACK" | awk -F': ' '/^Leap status/{print $2}')
	[ -n "$STRATUM" ] && [ "$STRATUM" -ge 1 ] && [ "$STRATUM" -lt 8 ] 2>/dev/null && [ "$LEAP" != "Not synchronised" ]
}

if [ "$MODE" = "--check" ]; then
	echo "=== Safe Reboot Readiness Check ==="
	if internet_is_up; then
		echo "Internet : UP"
	else
		echo "Internet : DOWN (scheduled reboot would auto-delay every ${RETRY_INTERVAL}s)"
	fi
	if chrony_is_synced; then
		echo "Chrony   : SYNCED (stratum $(chronyc tracking 2>/dev/null | awk '/^Stratum/{print $3}'))"
	else
		echo "Chrony   : NOT SYNCED / LOCAL HOLDOVER (stratum $(chronyc tracking 2>/dev/null | awk '/^Stratum/{print $3}'))"
	fi
	if [ -c /dev/rtc0 ]; then
		echo "HW RTC   : PRESENT (/dev/rtc0)"
	else
		echo "HW RTC   : NOT INSTALLED (relying on outage-delay + /etc/sysfixtime.stamp + Chrony)"
	fi
	exit 0
fi

# Prevent overlapping scheduled runs
if [ -f "$LOCKFILE" ]; then
	OLD_PID=$(cat "$LOCKFILE" 2>/dev/null || true)
	if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
		logger -t bpi-r3-cron "Safe reboot already waiting (PID ${OLD_PID}); exiting duplicate run"
		exit 0
	fi
fi
echo "$$" > "$LOCKFILE"
trap 'rm -f "$LOCKFILE"' EXIT

if [ "$MODE" != "--force" ]; then
	WAITED=0
	DELAYED=0

	while ! internet_is_up; do
		if [ "$DELAYED" -eq 0 ]; then
			logger -t bpi-r3-cron "Internet outage detected at scheduled reboot — delaying reboot to preserve Chrony NTP time"
			DELAYED=1
		fi
		if [ "$WAITED" -ge "$MAX_WAIT_SECONDS" ]; then
			logger -t bpi-r3-cron "Internet still down after ${MAX_WAIT_SECONDS}s — skipping this week's reboot to keep Chrony time intact"
			exit 0
		fi
		sleep "$RETRY_INTERVAL"
		WAITED=$((WAITED + RETRY_INTERVAL))
	done

	if [ "$DELAYED" -eq 1 ]; then
		logger -t bpi-r3-cron "Internet restored after ${WAITED}s — waiting ${STABILIZE_SECONDS}s to confirm link stability"
		sleep "$STABILIZE_SECONDS"
		if ! internet_is_up; then
			logger -t bpi-r3-cron "Internet dropped again during stabilization — aborting reboot for safety"
			exit 0
		fi
		# Ask Chrony to re-check upstream sources before rebooting
		chronyc -n onoffline >/dev/null 2>&1 || true
		sleep 15
	fi

	# Wait briefly if Chrony hasn't locked onto an upstream NTP/NTS source yet (up to 60s)
	NTP_WAIT=0
	while ! chrony_is_synced && [ "$NTP_WAIT" -lt 60 ]; do
		sleep 5
		NTP_WAIT=$((NTP_WAIT + 5))
	done
fi

logger -t bpi-r3-cron "Internet & time verified — saving timestamp/RTC and executing safe reboot"
/usr/local/bin/bpi-r3-rtc-sync.sh || true
# Update a timestamp inside /etc so OpenWrt sysfixtime restores near-exact time on boot even without an RTC
touch /etc/sysfixtime.stamp
sync
sleep 3
/sbin/reboot
