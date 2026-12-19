#!/bin/sh
# Post-boot installer for deferred optional userspace packages on the lean BPI-R3 image.
# All custom-kernel kmods (WireGuard, CAKE, BBR, USB, USB-ACM, USB-serial, exFAT/UTF-8,
# RTC DS1307/DS3231, AT24C32, PPS-GPIO), core networking, chrony-nts, mosquitto-ssl,
# avahi mDNS, SQM/CAKE + tc-full + LuCI, OpenSSH client/SFTP, disk/FS tools
# (incl. f2fsck/mkf2fs), bash, gpiod-tools, i2c-tools, LuCI ttyd/commands/irqbalance,
# and custom packages (luci-app-onu/onud, luci-app-rtc/rtcd) are already baked into the image.
#
# Usage:
#   bpi-r3-install-extras.sh --list
#   bpi-r3-install-extras.sh --all
#   bpi-r3-install-extras.sh <group> [group...]
#
# Note: If avahi-dbus-daemon is ever installed manually on a running image (not needed
# on baked images, where both configs exist before dbus starts), restart `dbus` before
# restarting `avahi-daemon` so dbus-daemon loads /etc/dbus-1/system.d/avahi-dbus.conf.
# Note: sysupgrade replaces /. Re-run this script after future firmware upgrades.

set -eu

PKG_VOIP="asterisk asterisk-app-stack asterisk-app-verbose asterisk-app-voicemail asterisk-bridge-native-rtp asterisk-bridge-simple asterisk-codec-alaw asterisk-codec-g722 asterisk-codec-ulaw asterisk-func-channel asterisk-pjsip asterisk-res-rtp-asterisk asterisk-res-srtp asterisk-res-timing-timerfd asterisk-sounds"
PKG_VOIP_LITE="siproxd"
PKG_NAS="samba4-server luci-app-samba4 wsdd2"
PKG_DOH="https-dns-proxy luci-app-https-dns-proxy ca-certificates"
PKG_VPN="wireguard-tools luci-proto-wireguard qrencode"
PKG_UPNP="miniupnpd-nftables luci-app-upnp"
PKG_NET_TOOLS="bind-dig bind-nslookup conntrack ethtool iftop ip-full iperf3 mtr-nojson socat tcpdump telnet-bsd"
PKG_CLI="bc btop gawk htop jq less nano ncdu tmux tree"
PKG_HW="adb lm-sensors pciutils picocom usbutils"

ALL_GROUPS="voip nas doh vpn upnp net-tools cli hw"

usage() {
	cat <<EOF
Usage:
  $0 --list                  List available package groups
  $0 --all                   Install all deferred optional packages (52)
  $0 <group> [group...]      Install one or more specific groups

Groups:
  voip        (15) Asterisk 23 PJSIP/SRTP VoIP PBX + sounds
  voip-lite    (1) siproxd lightweight transparent SIP/RTP proxy (single-phone, no PBX; alt to voip)
  nas          (3) Samba4 SMB2/3 server + LuCI + wsdd2
  doh          (3) https-dns-proxy + LuCI + ca-certificates
  vpn          (3) WireGuard userspace tools + LuCI + qrencode
  upnp         (2) miniupnpd-nftables + LuCI
  net-tools   (11) bind-dig, bind-nslookup, conntrack, ethtool, iftop, ip-full, iperf3, mtr-nojson, socat, tcpdump, telnet-bsd
  cli         (10) bc, btop, gawk, htop, jq, less, nano, ncdu, tmux, tree
  hw           (5) adb, lm-sensors, pciutils, picocom, usbutils
EOF
}

group_pkgs() {
	case "$1" in
		voip)      printf '%s' "$PKG_VOIP" ;;
		voip-lite) printf '%s' "$PKG_VOIP_LITE" ;;
		nas)       printf '%s' "$PKG_NAS" ;;
		doh)       printf '%s' "$PKG_DOH" ;;
		vpn)       printf '%s' "$PKG_VPN" ;;
		upnp)      printf '%s' "$PKG_UPNP" ;;
		net-tools) printf '%s' "$PKG_NET_TOOLS" ;;
		cli)       printf '%s' "$PKG_CLI" ;;
		hw)        printf '%s' "$PKG_HW" ;;
		*)         return 1 ;;
	esac
}

if [ "$#" -eq 0 ]; then
	usage
	exit 1
fi

TO_INSTALL=""
INSTALLED_DOH=0
INSTALLED_NAS=0
INSTALLED_VOIP_LITE=0

for arg in "$@"; do
	case "$arg" in
		--help|-h|--list)
			usage
			exit 0
			;;
		--all)
			for g in $ALL_GROUPS; do
				TO_INSTALL="${TO_INSTALL} $(group_pkgs "$g")"
			done
			INSTALLED_DOH=1
			INSTALLED_NAS=1
			;;
		*)
			if pkgs="$(group_pkgs "$arg")"; then
				TO_INSTALL="${TO_INSTALL} ${pkgs}"
				[ "$arg" = "doh" ] && INSTALLED_DOH=1
				[ "$arg" = "nas" ] && INSTALLED_NAS=1
				[ "$arg" = "voip-lite" ] && INSTALLED_VOIP_LITE=1
			else
				echo "ERROR: Unknown group '${arg}'." >&2
				usage >&2
				exit 1
			fi
			;;
	esac
done

# Deduplicate while preserving space separation
TO_INSTALL="$(printf '%s\n' $TO_INSTALL | awk '!seen[$0]++' | tr '\n' ' ')"
[ -n "$TO_INSTALL" ] || { echo "Nothing to install."; exit 0; }

echo "Updating apk package index..."
apk update || { echo "ERROR: 'apk update' failed. Check WAN connectivity and retry." >&2; exit 1; }

echo "Installing packages: ${TO_INSTALL}"
# shellcheck disable=SC2086
apk add ${TO_INSTALL}

if [ "$INSTALLED_DOH" -eq 1 ] && [ -x /etc/init.d/https-dns-proxy ]; then
	/etc/init.d/https-dns-proxy enable 2>/dev/null || true
	/etc/init.d/https-dns-proxy restart 2>/dev/null || true
fi

if [ "$INSTALLED_NAS" -eq 1 ]; then
	[ -x /etc/init.d/samba4 ] && /etc/init.d/samba4 enable 2>/dev/null || true
	[ -x /etc/init.d/wsdd2 ] && /etc/init.d/wsdd2 enable 2>/dev/null || true
fi

if [ "$INSTALLED_VOIP_LITE" -eq 1 ] && [ -x /etc/init.d/siproxd ]; then
	[ -x /etc/init.d/asterisk ] && /etc/init.d/asterisk disable 2>/dev/null && /etc/init.d/asterisk stop 2>/dev/null || true
	/etc/init.d/siproxd enable 2>/dev/null || true
	/etc/init.d/siproxd restart 2>/dev/null || true
fi

echo ""
echo "Done. Reminder: apk-installed packages are replaced on sysupgrade — re-run this script after upgrading."
