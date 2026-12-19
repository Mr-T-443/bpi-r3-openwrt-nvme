#!/bin/sh
# Sync NTP-disciplined system clock back to DS3231 hardware RTC (/dev/rtc0).
# Safe to run from cron (every 3 hours) and before scheduled reboots:
# refuses to write if /dev/rtc0 is missing, system clock looks unsynced (< 2026),
# or Chrony reports unsynchronised / local-only holdover.
#
# Usage:
#   bpi-r3-rtc-sync.sh          # Sync system UTC clock -> /dev/rtc0 if healthy
#   bpi-r3-rtc-sync.sh --check  # Dry-run readiness & clock comparison
#   bpi-r3-rtc-sync.sh --force  # Write even if NTP daemon check is unavailable

set -u

MODE="${1:-sync}"
RTC="/dev/rtc0"
HWCLOCK_BIN=$(command -v hwclock 2>/dev/null || true)

rtc_ready() {
	[ -c "$RTC" ] && [ -n "$HWCLOCK_BIN" ]
}

year_ok() {
	Y=$(date -u +%Y 2>/dev/null || echo 0)
	[ "$Y" -ge 2026 ] 2>/dev/null
}

ntp_synced() {
	if command -v chronyc >/dev/null 2>&1; then
		TRACK=$(chronyc tracking 2>/dev/null || true)
		STRATUM=$(echo "$TRACK" | awk '/^Stratum/{print $3}')
		LEAP=$(echo "$TRACK" | awk -F': ' '/^Leap status/{print $2}')
		[ -n "$STRATUM" ] && [ "$STRATUM" -ge 1 ] && [ "$STRATUM" -lt 8 ] 2>/dev/null && [ "$LEAP" != "Not synchronised" ]
		return $?
	fi
	# Fallback when running BusyBox ntpd (before Chrony is installed)
	pidof ntpd >/dev/null 2>&1
}

if [ "$MODE" = "--check" ]; then
	echo "=== DS3231 RTC Sync Readiness Check ==="
	if rtc_ready; then
		echo "RTC      : PRESENT ($RTC)"
		echo "RTC time : $("$HWCLOCK_BIN" -r -f "$RTC" -u 2>&1 || echo INVALID)"
	else
		echo "RTC      : MISSING ($RTC or hwclock)"
	fi
	echo "Sys UTC  : $(date -u)"
	if year_ok; then
		echo "Year OK  : YES"
	else
		echo "Year OK  : NO (< 2026)"
	fi
	if ntp_synced; then
		echo "NTP Sync : OK"
	else
		echo "NTP Sync : NOT SYNCED / NO DAEMON"
	fi
	exit 0
fi

if ! rtc_ready; then
	logger -t bpi-r3-rtcsync "Skipping RTC sync (${RTC} or hwclock unavailable)"
	exit 0
fi

if [ "$MODE" != "--force" ]; then
	if ! year_ok; then
		logger -t bpi-r3-rtcsync "Skipping RTC sync (system year < 2026; clock not yet valid)"
		exit 0
	fi
	if ! ntp_synced; then
		logger -t bpi-r3-rtcsync "Skipping RTC sync (NTP not synchronized)"
		exit 0
	fi
fi

if "$HWCLOCK_BIN" -w -f "$RTC" -u >/dev/null 2>&1; then
	logger -t bpi-r3-rtcsync "Synced system clock to ${RTC}: $(date -u)"
else
	logger -t bpi-r3-rtcsync "ERROR: failed to write system clock to ${RTC}"
	exit 1
fi
