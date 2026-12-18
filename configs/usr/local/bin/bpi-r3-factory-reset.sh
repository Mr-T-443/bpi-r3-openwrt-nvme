#!/bin/sh
# Banana Pi BPI-R3 — Safe Native-NVMe Factory Reset Utility
# Restores the clean optimized BPI-R3 NVMe baseline (WAN/PPPoE left on default DHCP).
# Preserves /etc/config/ubootenv, SSH keys/host keys, root password, Samba auth, and /srv data.
# Usage:
#   bpi-r3-factory-reset.sh [--yes]

set -eu

AUTO_YES=0
for arg in "$@"; do
	case "$arg" in
		--yes) AUTO_YES=1 ;;
		*) echo "Usage: $0 [--yes]"; exit 1 ;;
	esac
done

SNAP="/usr/share/bpi-r3/pristine-etc-config.tar.gz"
GOLDEN="/usr/share/bpi-r3/golden-files.tar.gz"
[ -s "$SNAP" ] || { echo "ERROR: Missing factory snapshot $SNAP"; exit 1; }

SNAP_CHECK="/tmp/bpi-r3-snap-check.$$"
trap 'rm -rf "$SNAP_CHECK"' EXIT
rm -rf "$SNAP_CHECK"
mkdir -p "$SNAP_CHECK"
if ! tar -xzf "$SNAP" -C "$SNAP_CHECK"; then
	echo "ERROR: Factory snapshot $SNAP failed to extract — /etc/config untouched."
	exit 1
fi
for req in etc/config/dhcp etc/config/firewall etc/config/uhttpd; do
	if [ ! -s "${SNAP_CHECK}/${req}" ]; then
		echo "ERROR: Factory snapshot $SNAP is incomplete (missing ${req}) — /etc/config untouched."
		echo "Run 'sysupgrade -n <nvme-sysupgrade.tar>' or 'bpi-r3-upgrade.sh install --fresh' instead."
		exit 1
	fi
done
if ! grep -q '^config dnsmasq' "${SNAP_CHECK}/etc/config/dhcp"; then
	echo "ERROR: Factory snapshot $SNAP is missing 'config dnsmasq' in dhcp — /etc/config untouched."
	echo "Run 'sysupgrade -n <nvme-sysupgrade.tar>' or 'bpi-r3-upgrade.sh install --fresh' instead."
	exit 1
fi
if [ -f "$GOLDEN" ] && ! tar -tzf "$GOLDEN" >/dev/null 2>&1; then
	echo "ERROR: Golden snapshot $GOLDEN is corrupt — /etc/config untouched."
	exit 1
fi
rm -rf "$SNAP_CHECK"

if [ "$AUTO_YES" -ne 1 ]; then
	echo "This will reset all /etc/config/* settings back to the clean BPI-R3 NVMe baseline:"
	echo "  - Preserves: /etc/config/ubootenv, SSH keys/host keys, root password, Samba auth, and /srv"
	echo "  - Restores : OpenSSH, dnsmasq-full + https-dns-proxy (DoH), Avahi mDNS, Samba4, Chrony NTS, PPE offload"
	echo "  - Leaves   : WAN on default DHCP (PPPoE untouched)"
	printf "Type RESET to continue: "
	read -r ans
	[ "$ans" = "RESET" ] || { echo "Aborted."; exit 1; }
fi

echo "Saving protected board/auth files..."
cp -a /etc/config/ubootenv /tmp/ubootenv.save 2>/dev/null || true

echo "Restoring pristine factory /etc/config baseline..."
rm -rf /etc/config/*
tar -xzf "$SNAP" -C /
[ -f /tmp/ubootenv.save ] && mv -f /tmp/ubootenv.save /etc/config/ubootenv

echo "Regenerating hardware board defaults (/bin/config_generate)..."
rm -f /etc/config/network /etc/config/system
/bin/config_generate

if [ -f "$GOLDEN" ]; then
	echo "Restoring golden service configs & credentials..."
	tar -xzpf "$GOLDEN" -C /
fi

echo "Applying clean BPI-R3 NVMe baseline..."
/usr/local/bin/bpi-r3-apply-baseline.sh

sync
echo "Factory reset complete! Rebooting into clean OpenWrt..."
(sleep 1; reboot) >/dev/null 2>&1 &
