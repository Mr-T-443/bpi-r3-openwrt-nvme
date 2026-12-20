#!/bin/sh
# Outage-aware safe reboot for Banana Pi BPI-R3
# Delays scheduled reboots during ISP outages to preserve NTP-disciplined time.
# Before rebooting: syncs DS3231 RTC, trims NVMe SSD (fstrim), stamps sysfixtime, syncs.
# Usage:
#   bpi-r3-safe-reboot.sh           # Delays until internet + Chrony NTP are up
#   bpi-r3-safe-reboot.sh --check   # Dry-run check of internet & Chrony status
#   bpi-r3-safe-reboot.sh --force   # Reboot immediately (still saves timestamp)

set -u

LOCKFILE="/var/run/bpi-r3-safe-reboot.lock"
RETRY_INTERVAL=300
MAX_WAIT_SECONDS=43200
STABILIZE_SECONDS=60
MODE="${1:-normal}"

internet_is_up() {
	ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1 && return 0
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
	if command -v chronyc >/dev/null 2>&1; then
		if chrony_is_synced; then
			echo "Chrony   : SYNCED (stratum $(chronyc tracking 2>/dev/null | awk '/^Stratum/{print $3}'))"
		else
			echo "Chrony   : NOT SYNCED / LOCAL HOLDOVER (stratum $(chronyc tracking 2>/dev/null | awk '/^Stratum/{print $3}'))"
		fi
	else
		echo "NTP      : BusyBox ntpd (Chrony not installed)"
	fi
	exit 0
fi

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
			logger -t bpi-r3-cron "Internet outage detected — delaying reboot to preserve NTP time"
			DELAYED=1
		fi
		if [ "$WAITED" -ge "$MAX_WAIT_SECONDS" ]; then
			logger -t bpi-r3-cron "Internet still down after ${MAX_WAIT_SECONDS}s — skipping scheduled reboot"
			exit 0
		fi
		sleep "$RETRY_INTERVAL"
		WAITED=$((WAITED + RETRY_INTERVAL))
	done

	if [ "$DELAYED" -eq 1 ]; then
		sleep "$STABILIZE_SECONDS"
		internet_is_up || exit 0
		chronyc -n onoffline >/dev/null 2>&1 || true
		sleep 15
	fi

	NTP_WAIT=0
	while ! chrony_is_synced && [ "$NTP_WAIT" -lt 60 ]; do
		sleep 5
		NTP_WAIT=$((NTP_WAIT + 5))
	done
fi

logger -t bpi-r3-cron "Syncing RTC, trimming NVMe, saving timestamp and executing safe reboot"
if [ -x /usr/local/bin/bpi-r3-rtc-sync.sh ]; then
	/usr/local/bin/bpi-r3-rtc-sync.sh
fi
FSTRIM_BIN=$(command -v fstrim 2>/dev/null || true)
if [ -n "$FSTRIM_BIN" ]; then
	"$FSTRIM_BIN" -v / 2>&1 | logger -t bpi-r3-fstrim
else
	logger -t bpi-r3-fstrim "fstrim not installed; skipping NVMe TRIM"
fi
if [ -x /usr/sbin/nlbw ] && pidof nlbwmon >/dev/null 2>&1; then
	/usr/sbin/nlbw -c commit >/dev/null 2>&1 && logger -t bpi-r3-cron "Committed nlbwmon database to NVMe" || logger -t bpi-r3-cron "WARNING: nlbw -c commit failed"
fi
touch /etc/sysfixtime.stamp
sync
sleep 3
/sbin/reboot
