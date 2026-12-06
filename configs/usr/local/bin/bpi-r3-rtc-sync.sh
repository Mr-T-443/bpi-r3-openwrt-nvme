#!/bin/sh
# Sync Chrony-disciplined UTC time to DS1307 hardware RTC (/dev/rtc0)
# Only writes when Chrony is genuinely synced to an upstream NTP/NTS source (stratum < 8).
[ -c /dev/rtc0 ] || exit 0
STRATUM=$(chronyc tracking 2>/dev/null | awk '/^Stratum/{print $3}')
if [ -n "$STRATUM" ] && [ "$STRATUM" -ge 1 ] && [ "$STRATUM" -lt 8 ] 2>/dev/null; then
	hwclock -w -u 2>/dev/null && logger -t ds1307-rtc "Synced UTC to /dev/rtc0 (chrony stratum ${STRATUM})"
fi
