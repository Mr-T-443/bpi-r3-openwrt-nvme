#!/bin/sh
# Banana Pi BPI-R3 — Safe Native-NVMe Factory Reset Utility
# Restores a clean, fully optimized, pre-authenticated baseline (PPPoE untouched).
# Preserves /etc/config/ubootenv, SSH keys, root password, AdGuard Home, Samba4, and Mosquitto auth.
# Usage:
#   bpi-r3-factory-reset.sh [--keep-wg] [--yes]

set -eu

KEEP_WG=0
AUTO_YES=0
for arg in "$@"; do
	case "$arg" in
		--keep-wg) KEEP_WG=1 ;;
		--yes)     AUTO_YES=1 ;;
		*) echo "Usage: $0 [--keep-wg] [--yes]"; exit 1 ;;
	esac
done

SNAP="/usr/share/bpi-r3/pristine-etc-config.tar.gz"
GOLDEN="/usr/share/bpi-r3/golden-files.tar.gz"
[ -f "$SNAP" ] || { echo "ERROR: Missing factory snapshot $SNAP"; exit 1; }

if [ "$AUTO_YES" -ne 1 ]; then
	echo "This will reset all /etc/config/* settings back to your clean optimized BPI-R3 baseline:"
	echo "  - Preserves: /etc/config/ubootenv, SSH keys/host keys, root password, Samba4/MQTT/AdGuard Home auth"
	echo "  - Restores : OpenSSH, AdGuard Home 1.0.1 (DoH3/DoT/DoQ) + dnsmasq-full:5354, Samba4, Aria2, Mosquitto, Chrony NTS, Performance/QoS"
	echo "  - Leaves   : WAN on default DHCP (PPPoE untouched) and /srv user data untouched"
	printf "Type RESET to continue: "
	read -r ans
	[ "$ans" = "RESET" ] || { echo "Aborted."; exit 1; }
fi

echo "Saving protected board/auth files..."
cp -a /etc/config/ubootenv /tmp/ubootenv.save 2>/dev/null || true
[ "$KEEP_WG" -eq 1 ] && tar -czf /tmp/wg.save /etc/wireguard 2>/dev/null || true

echo "Restoring pristine factory /etc/config baseline..."
rm -rf /etc/config/*
tar -xzf "$SNAP" -C /
[ -f /tmp/ubootenv.save ] && mv -f /tmp/ubootenv.save /etc/config/ubootenv

echo "Regenerating hardware board defaults (/bin/config_generate)..."
rm -f /etc/config/network /etc/config/system
/bin/config_generate

if [ -f "$GOLDEN" ]; then
	echo "Restoring baked golden service configs & credentials..."
	tar -xzpf "$GOLDEN" -C /
fi

if [ "$KEEP_WG" -eq 1 ] && [ -f /tmp/wg.save ]; then
	tar -xzf /tmp/wg.save -C /
	rm -f /tmp/wg.save
fi

echo "Applying clean BPI-R3 NVMe baseline optimizations..."
/usr/local/bin/bpi-r3-apply-baseline.sh

sync
echo "Factory reset complete! Rebooting into clean optimized OpenWrt..."
(sleep 1; reboot) >/dev/null 2>&1 &
