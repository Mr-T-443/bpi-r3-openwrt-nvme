#!/bin/sh
# Banana Pi BPI-R3 — NVMe GitHub Releases Attended-Style Upgrade & Rollback Utility
# Replaces stock OpenWrt ASU/owut (which cannot build built-in NVMe kernels).
#
# Usage:
#   bpi-r3-upgrade.sh check                       # Check GitHub Releases for newer stable firmware
#   bpi-r3-upgrade.sh list                        # List available releases (for upgrade or rollback)
#   bpi-r3-upgrade.sh install [vX.Y.Z] [--fresh]  # Download, verify SHA-256, validate & sysupgrade
#   bpi-r3-upgrade.sh rollback-kernel             # Restore /boot/openwrt-bpi-r3.itb.bak

set -eu

REPO="${BPI_R3_REPO:-Mr-T-443/bpi-r3-openwrt-nvme}"
API_BASE="https://api.github.com/repos/${REPO}/releases"
UA="bpi-r3-openwrt-nvme-updater/1.0"

current_version() {
	if [ -f /etc/openwrt_release ]; then
		awk -F"'" '/^DISTRIB_RELEASE=/{print "v"$2; exit}' /etc/openwrt_release
	else
		echo "unknown"
	fi
}

fetch_json() {
	curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 -A "$UA" "$1"
}

cmd_list() {
	echo "Installed release : $(current_version)"
	echo "Repository        : ${REPO}"
	echo ""
	echo "Available stable GitHub Releases:"
	fetch_json "${API_BASE}?per_page=15" \
		| jsonfilter -e '@[*].tag_name' 2>/dev/null \
		| grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
		| sed 's/^/  - /'
}

cmd_check() {
	local cur latest
	cur="$(current_version)"
	latest="$(fetch_json "${API_BASE}/latest" | jsonfilter -e '@.tag_name' 2>/dev/null || true)"
	[ -n "$latest" ] || { echo "ERROR: Unable to query latest release from ${REPO}" >&2; exit 1; }
	echo "Installed release : ${cur}"
	echo "Latest release    : ${latest}"
	if [ "$cur" = "$latest" ]; then
		echo "Status            : Up to date."
	else
		echo "Status            : Update available (${cur} -> ${latest})."
		echo "Run: bpi-r3-upgrade.sh install ${latest}"
	fi
}

cmd_rollback_kernel() {
	grep -q ' /boot ' /proc/mounts 2>/dev/null || mount -L BPI-BOOT /boot
	if [ ! -f /boot/openwrt-bpi-r3.itb.bak ]; then
		echo "ERROR: /boot/openwrt-bpi-r3.itb.bak not found." >&2
		exit 1
	fi
	cp -f /boot/openwrt-bpi-r3.itb.bak /boot/openwrt-bpi-r3.itb
	[ -f /boot/uEnv.txt.bak ] && cp -f /boot/uEnv.txt.bak /boot/uEnv.txt
	sync
	echo "Restored /boot/openwrt-bpi-r3.itb from .itb.bak. Reboot when ready."
}

cmd_install() {
	local tag="" fresh=0 arg
	for arg in "$@"; do
		case "$arg" in
			--fresh|-n) fresh=1 ;;
			v*)         tag="$arg" ;;
			*)          echo "Unknown argument: $arg" >&2; exit 1 ;;
		esac
	done

	if ! grep -q 'root=/dev/nvme0n1' /proc/cmdline 2>/dev/null; then
		echo "ERROR: Router is not booted natively from NVMe (/dev/nvme0n1)." >&2
		exit 1
	fi

	local rel_url rel_json
	if [ -n "$tag" ]; then
		rel_url="${API_BASE}/tags/${tag}"
	else
		rel_url="${API_BASE}/latest"
	fi

	echo "Fetching release metadata from ${rel_url}..."
	rel_json="$(fetch_json "$rel_url")"
	tag="$(printf '%s' "$rel_json" | jsonfilter -e '@.tag_name')"

	local tar_url sum_url tar_name
	tar_url="$(printf '%s' "$rel_json" | jsonfilter -e '@.assets[*].browser_download_url' | grep -E 'nvme-sysupgrade\.tar$' | head -n 1 || true)"
	sum_url="$(printf '%s' "$rel_json" | jsonfilter -e '@.assets[*].browser_download_url' | grep -E '/SHA256SUMS$' | head -n 1 || true)"

	if [ -z "$tar_url" ] || [ -z "$sum_url" ]; then
		echo "ERROR: Release ${tag} does not include an nvme-sysupgrade.tar asset or SHA256SUMS." >&2
		exit 1
	fi

	tar_name="$(basename "$tar_url")"
	local work="/tmp/bpi-r3-upgrade"
	rm -rf "$work"
	mkdir -p "$work"

	echo "Downloading SHA256SUMS and ${tar_name} (${tag})..."
	curl -fL --retry 3 --retry-delay 2 -A "$UA" -o "${work}/SHA256SUMS" "$sum_url"
	curl -fL --retry 3 --retry-delay 2 -A "$UA" -o "${work}/${tar_name}" "$tar_url"

	echo "Verifying SHA-256 checksum..."
	local exp_sha got_sha
	exp_sha="$(awk -v f="$tar_name" '$2 == f || $2 == "*"f {print $1; exit}' "${work}/SHA256SUMS")"
	[ -n "$exp_sha" ] || { echo "ERROR: ${tar_name} not listed in SHA256SUMS." >&2; exit 1; }
	got_sha="$(sha256sum "${work}/${tar_name}" | awk '{print $1}')"
	if [ "$exp_sha" != "$got_sha" ]; then
		echo "ERROR: SHA-256 mismatch! Expected ${exp_sha}, got ${got_sha}." >&2
		rm -rf "$work"
		exit 1
	fi
	echo "SHA-256 verified OK (${got_sha})."

	echo "Running sysupgrade dry-run validation..."
	if [ "$fresh" -eq 1 ]; then
		sysupgrade -T -n "${work}/${tar_name}"
		echo "Starting NVMe sysupgrade to ${tag} (clean config, preserving /srv)..."
		exec sysupgrade -n "${work}/${tar_name}"
	else
		sysupgrade -T "${work}/${tar_name}"
		echo "Starting NVMe sysupgrade to ${tag} (preserving all configs & /srv)..."
		exec sysupgrade "${work}/${tar_name}"
	fi
}

case "${1:-}" in
	check)           cmd_check ;;
	list)            cmd_list ;;
	install)         shift; cmd_install "$@" ;;
	rollback-kernel) cmd_rollback_kernel ;;
	*)
		echo "Usage:"
		echo "  $0 check                       # Check for newer stable firmware release"
		echo "  $0 list                        # List available GitHub Releases (upgrade / rollback)"
		echo "  $0 install [vX.Y.Z] [--fresh]  # Download, verify SHA-256, and run NVMe sysupgrade"
		echo "  $0 rollback-kernel             # Restore /boot/openwrt-bpi-r3.itb.bak"
		exit 1
		;;
esac
