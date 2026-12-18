#!/bin/sh
# Banana Pi BPI-R3 — Post-Boot Optional Package Installer
# Installs userspace packages deferred from the lean native-NVMe firmware build.
# All kernel modules (kmod-*), core NVMe/SFP/ONU, dnsmasq-full, openssh-server,
# bash, gpiod-tools, i2c-tools, ttyd, irqbalance & luci-app-commands are already baked in.
#
# Usage:
#   bpi-r3-install-extras.sh --list
#   bpi-r3-install-extras.sh --all
#   bpi-r3-install-extras.sh <group> [group...]
#
# Example:
#   bpi-r3-install-extras.sh doh time vpn sqm cli
#
# Note: sysupgrade replaces /. Re-run this script after future firmware upgrades.

set -eu

PKG_VOIP="asterisk asterisk-app-stack asterisk-app-verbose asterisk-app-voicemail asterisk-bridge-native-rtp asterisk-bridge-simple asterisk-codec-alaw asterisk-codec-g722 asterisk-codec-ulaw asterisk-func-channel asterisk-pjsip asterisk-res-rtp-asterisk asterisk-res-srtp asterisk-res-timing-timerfd asterisk-sounds"
PKG_NAS="samba4-server luci-app-samba4 wsdd2"
PKG_MQTT="mosquitto-ssl mosquitto-client-ssl"
PKG_DOH="https-dns-proxy luci-app-https-dns-proxy ca-certificates"
PKG_MDNS="avahi-dbus-daemon avahi-utils"
PKG_TIME="chrony-nts"
PKG_VPN="wireguard-tools luci-proto-wireguard qrencode"
PKG_SQM="sqm-scripts luci-app-sqm tc-full"
PKG_UPNP="miniupnpd-nftables luci-app-upnp"
PKG_SSH_EXTRAS="openssh-client openssh-sftp-server openssh-sftp-avahi-service"
PKG_DISK="fstrim gdisk lsblk nvme-cli parted rsync smartmontools wipefs"
PKG_NET_TOOLS="bind-dig bind-nslookup conntrack ethtool iftop ip-full iperf3 mtr-nojson socat tcpdump telnet-bsd"
PKG_CLI="bc btop gawk htop jq less nano ncdu tmux tree"
PKG_HW="adb lm-sensors pciutils picocom usbutils"

ALL_GROUPS="voip nas mqtt doh mdns time vpn sqm upnp ssh-extras disk net-tools cli hw"

usage() {
	cat <<EOF
Usage:
  $0 --list                  List available package groups
  $0 --all                   Install all deferred optional packages (71)
  $0 <group> [group...]      Install one or more specific groups

Groups:
  voip        (15) Asterisk 23 PJSIP/SRTP VoIP PBX + sounds
  nas          (3) Samba4 SMB2/3 server + LuCI + wsdd2
  mqtt         (2) Mosquitto MQTT broker (SSL/WS) + client
  doh          (3) https-dns-proxy + LuCI + ca-certificates
  mdns         (2) Avahi mDNS daemon + utils
  time         (1) Chrony NTS time server/client
  vpn          (3) WireGuard userspace tools + LuCI + qrencode
  sqm          (3) SQM scripts + LuCI + tc-full
  upnp         (2) miniupnpd-nftables + LuCI
  ssh-extras   (3) openssh-client, SFTP server & Avahi service
  disk         (8) fstrim, gdisk, lsblk, nvme-cli, parted, rsync, smartmontools, wipefs
  net-tools   (11) bind-dig, bind-nslookup, conntrack, ethtool, iftop, ip-full, iperf3, mtr-nojson, socat, tcpdump, telnet-bsd
  cli         (10) bc, btop, gawk, htop, jq, less, nano, ncdu, tmux, tree
  hw           (5) adb, lm-sensors, pciutils, picocom, usbutils
EOF
}

group_pkgs() {
	case "$1" in
		voip)       printf '%s' "$PKG_VOIP" ;;
		nas)        printf '%s' "$PKG_NAS" ;;
		mqtt)       printf '%s' "$PKG_MQTT" ;;
		doh)        printf '%s' "$PKG_DOH" ;;
		mdns)       printf '%s' "$PKG_MDNS" ;;
		time)       printf '%s' "$PKG_TIME" ;;
		vpn)        printf '%s' "$PKG_VPN" ;;
		sqm)        printf '%s' "$PKG_SQM" ;;
		upnp)       printf '%s' "$PKG_UPNP" ;;
		ssh-extras) printf '%s' "$PKG_SSH_EXTRAS" ;;
		disk)       printf '%s' "$PKG_DISK" ;;
		net-tools)  printf '%s' "$PKG_NET_TOOLS" ;;
		cli)        printf '%s' "$PKG_CLI" ;;
		hw)         printf '%s' "$PKG_HW" ;;
		*)          return 1 ;;
	esac
}

if [ "$#" -eq 0 ]; then
	usage
	exit 1
fi

TO_INSTALL=""
INSTALLED_TIME=0
INSTALLED_DOH=0
INSTALLED_NAS=0
INSTALLED_MQTT=0
INSTALLED_MDNS=0

for arg in "$@"; do
	case "$arg" in
		--help|-h)
			usage
			exit 0
			;;
		--list)
			usage
			exit 0
			;;
		--all)
			for g in $ALL_GROUPS; do
				TO_INSTALL="${TO_INSTALL} $(group_pkgs "$g")"
			done
			INSTALLED_TIME=1
			INSTALLED_DOH=1
			INSTALLED_NAS=1
			INSTALLED_MQTT=1
			INSTALLED_MDNS=1
			;;
		*)
			if pkgs="$(group_pkgs "$arg")"; then
				TO_INSTALL="${TO_INSTALL} ${pkgs}"
				[ "$arg" = "time" ] && INSTALLED_TIME=1
				[ "$arg" = "doh" ] && INSTALLED_DOH=1
				[ "$arg" = "nas" ] && INSTALLED_NAS=1
				[ "$arg" = "mqtt" ] && INSTALLED_MQTT=1
				[ "$arg" = "mdns" ] && INSTALLED_MDNS=1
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

if [ "$INSTALLED_TIME" -eq 1 ] && [ -x /etc/init.d/chronyd ]; then
	/etc/init.d/sysntpd disable 2>/dev/null || true
	/etc/init.d/sysntpd stop 2>/dev/null || true
	uci -q set system.ntp.enabled='0' && uci -q set system.ntp.enable_server='0' && uci commit system || true
	/etc/init.d/chronyd enable 2>/dev/null || true
	/etc/init.d/chronyd restart 2>/dev/null || true
fi

if [ "$INSTALLED_DOH" -eq 1 ] && [ -x /etc/init.d/https-dns-proxy ]; then
	/etc/init.d/https-dns-proxy enable 2>/dev/null || true
	/etc/init.d/https-dns-proxy restart 2>/dev/null || true
fi

if [ "$INSTALLED_NAS" -eq 1 ]; then
	[ -x /etc/init.d/samba4 ] && /etc/init.d/samba4 enable 2>/dev/null || true
	[ -x /etc/init.d/wsdd2 ] && /etc/init.d/wsdd2 enable 2>/dev/null || true
fi

if [ "$INSTALLED_MQTT" -eq 1 ] && [ -x /etc/init.d/mosquitto ]; then
	/etc/init.d/mosquitto enable 2>/dev/null || true
	/etc/init.d/mosquitto restart 2>/dev/null || true
fi

if [ "$INSTALLED_MDNS" -eq 1 ] && [ -x /etc/init.d/avahi-daemon ]; then
	/etc/init.d/avahi-daemon enable 2>/dev/null || true
	/etc/init.d/avahi-daemon restart 2>/dev/null || true
fi

echo ""
echo "Done. Reminder: apk-installed packages are replaced on sysupgrade — re-run this script after upgrading."
