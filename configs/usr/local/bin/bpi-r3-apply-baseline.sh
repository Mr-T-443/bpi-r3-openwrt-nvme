#!/bin/sh
# Banana Pi BPI-R3 — Reusable Clean Baseline Configuration Script
# Executed on first boot, during bpi-r3-factory-reset.sh, and in --upgrade-safe mode after sysupgrade.
# IMPORTANT: Leaves network.wan / PPPoE untouched so user WAN settings are never clobbered.

set -e

UPGRADE_SAFE=0
[ "${1:-}" = "--upgrade-safe" ] && UPGRADE_SAFE=1

# 0. Ensure critical directory structure, permissions & 'nas' group (always safe on fresh + upgrade)
if ! grep -q '^nas:' /etc/group; then
	echo 'nas:x:1000:root' >> /etc/group
else
	if ! grep -qE '^nas:[^:]*:[^:]*:(.*,)?root(,|$)' /etc/group; then
		sed -i 's/^\(nas:[^:]*:[^:]*:\)$/\1root/; s/^\(nas:[^:]*:[^:]*:[^[:space:]]\+\)$/\1,root/' /etc/group
	fi
fi

mkdir -p /srv/share /etc/chrony/nts /etc/mosquitto/data /boot /root/.ssh /usr/share/bpi-r3
chmod 750 /root
chmod 700 /root/.ssh
[ -f /root/.ssh/authorized_keys ] && chmod 600 /root/.ssh/authorized_keys
for k in /etc/ssh/ssh_host_*_key; do
	[ -f "$k" ] && chmod 600 "$k"
done
for k in /etc/ssh/ssh_host_*_key.pub; do
	[ -f "$k" ] && chmod 644 "$k"
done
[ -f /etc/samba/smbpasswd ] && chmod 600 /etc/samba/smbpasswd
[ -f /etc/samba/secrets.tdb ] && chmod 600 /etc/samba/secrets.tdb
if [ -f /etc/asterisk/pjsip.conf ]; then
	chown root:asterisk /etc/asterisk/pjsip.conf 2>/dev/null || true
	chmod 640 /etc/asterisk/pjsip.conf
fi

chown root:nas /srv/share
chmod 2775 /srv/share

if grep -q '^chrony:' /etc/passwd; then
	chown -R chrony:chrony /etc/chrony/nts
	touch /etc/chrony/drift
	chown chrony:chrony /etc/chrony/drift
fi
if grep -q '^mosquitto:' /etc/passwd; then
	chown -R mosquitto:mosquitto /etc/mosquitto/data
	[ -f /etc/mosquitto/passwd ] || ( umask 077; touch /etc/mosquitto/passwd )
	chown mosquitto:mosquitto /etc/mosquitto/passwd
	chmod 600 /etc/mosquitto/passwd
fi
if [ -f /etc/init.d/mosquitto ] && ! grep -q 'limits nofile' /etc/init.d/mosquitto; then
	sed -i '/procd_set_param respawn/a\	procd_set_param limits nofile="4096 4096"' /etc/init.d/mosquitto
fi

# Ensure NVMe FAT32 boot partition (BPI-BOOT) auto-mounts at /boot
touch /etc/config/fstab
if ! uci -q get fstab.@global[0] >/dev/null 2>&1; then
	uci add fstab global >/dev/null
	uci set fstab.@global[0].anon_swap='0'
	uci set fstab.@global[0].anon_mount='0'
	uci set fstab.@global[0].auto_swap='1'
	uci set fstab.@global[0].auto_mount='1'
	uci set fstab.@global[0].check_fs='0'
fi
if ! uci show fstab 2>/dev/null | grep -q "target='/boot'"; then
	SEC=$(uci add fstab mount)
	uci set fstab.${SEC}.label='BPI-BOOT'
	uci set fstab.${SEC}.target='/boot'
	uci set fstab.${SEC}.fstype='vfat'
	uci set fstab.${SEC}.options='rw,noatime,fmask=0022,dmask=0022'
	uci set fstab.${SEC}.enabled='1'
fi
uci commit fstab

# Ensure LuCI ubus JSON-RPC endpoint is always active on uhttpd
if [ -f /etc/config/uhttpd ] && uci -q get uhttpd.main >/dev/null 2>&1; then
	uci set uhttpd.main.ubus_prefix='/ubus'
	uci commit uhttpd
fi

# Ensure core daemons are enabled (safe on upgrades if new service files were extracted)
for svc in bpi-r3-perf bpi-r3-rtc-pps bpi-r3-dnssec-time chronyd dnsmasq https-dns-proxy avahi-daemon mosquitto samba4 wsdd2 irqbalance ttyd sshd cron onud; do
	/etc/init.d/${svc} enable 2>/dev/null || true
done
for svc in sysntpd; do
	[ -x /etc/init.d/chronyd ] && /etc/init.d/${svc} disable 2>/dev/null || true
done
/etc/init.d/ubihealthd disable 2>/dev/null || true

# Stop here when invoked after sysupgrade with preserved user configuration
if [ "$UPGRADE_SAFE" -eq 1 ]; then
	exit 0
fi

# 1. Apply pre-baked root password hash (private local build overlay only, if present)
if [ -s /usr/share/bpi-r3/root.shadow.hash ] && [ -f /etc/shadow ]; then
	ROOT_HASH=$(tr -d '\r\n' < /usr/share/bpi-r3/root.shadow.hash)
	if [ -n "$ROOT_HASH" ]; then
		awk -F: -v OFS=: -v h="$ROOT_HASH" '$1 == "root" { $2 = h } { print }' /etc/shadow > /etc/shadow.bpi.tmp
		chmod 600 /etc/shadow.bpi.tmp
		mv -f /etc/shadow.bpi.tmp /etc/shadow
	fi
fi

# 2. Hostname, Timezone & NTP (disable busybox sysntpd only when chronyd is installed)
if uci -q get system.@system[0] >/dev/null 2>&1; then
	uci set system.@system[0].hostname='bpir3'
	uci set system.@system[0].zonename='UTC'
	uci set system.@system[0].timezone='UTC'
	uci set system.@system[0].cronloglevel='7'
fi
if [ -x /etc/init.d/chronyd ] && uci -q get system.ntp >/dev/null 2>&1; then
	uci set system.ntp.enabled='0'
	uci set system.ntp.enable_server='0'
fi
uci commit system 2>/dev/null || true

# 3. Native Dual-Stack IPv4 + IPv6 (permanent RFC 4193 ULA + PD + Packet Steering)
ULA=$(uci -q get network.globals.ula_prefix || echo auto)
if [ "$ULA" = "auto" ] || [ -z "$ULA" ]; then
	R1=$(hexdump -n 1 -e '"%02x"' /dev/urandom)
	R2=$(hexdump -n 2 -e '"%04x"' /dev/urandom)
	R3=$(hexdump -n 2 -e '"%04x"' /dev/urandom)
	ULA="fd${R1}:${R2}:${R3}::/48"
	uci set network.globals.ula_prefix="$ULA"
	uci set network.globals.dhcp_default_duid="0004$(hexdump -n 16 -e '"%02x"' /dev/urandom)"
fi
uci set network.globals.packet_steering='1'
uci set network.lan.ip6assign='60'
uci commit network

LAN4=$(uci -q get network.lan.ipaddr | cut -d/ -f1)
[ -z "$LAN4" ] && LAN4='192.168.1.1'
LAN6=$(echo "$ULA" | sed 's|::/.*|::1|')

# 4. DHCPv4, DHCPv6, SLAAC, RA, Local Hostname Resolution & DoH Integration
# dnsmasq-full owns port 53; https-dns-proxy natively manages noresolv=1 and
# 127.0.0.1#5053/#5054 via dnsmasq_config_update='*' (so disabling DoH in LuCI
# cleanly restores ISP DNS fallback). Avahi owns mDNS .local on UDP/5353.
if uci -q get dhcp.@dnsmasq[0] >/dev/null 2>&1; then
	uci set dhcp.@dnsmasq[0].port='53'
	uci set dhcp.@dnsmasq[0].domain='lan'
	uci set dhcp.@dnsmasq[0].local='/lan/'
	uci set dhcp.@dnsmasq[0].confdir='/tmp/dnsmasq.d'
	uci set dhcp.@dnsmasq[0].domainneeded='1'
	uci set dhcp.@dnsmasq[0].boguspriv='1'
	uci set dhcp.@dnsmasq[0].expandhosts='1'
	uci set dhcp.@dnsmasq[0].localise_queries='1'
	uci set dhcp.@dnsmasq[0].rebind_protection='1'
	uci set dhcp.@dnsmasq[0].rebind_localhost='1'
	uci set dhcp.@dnsmasq[0].cachesize='1500'
	uci set dhcp.@dnsmasq[0].dnssec='1'
	uci set dhcp.@dnsmasq[0].dnsseccheckunsigned='1'
	uci set dhcp.@dnsmasq[0].noresolv='0'
	uci -q delete dhcp.@dnsmasq[0].server || true
	uci -q delete dhcp.@dnsmasq[0].doh_server || true
	uci -q delete dhcp.@dnsmasq[0].doh_backup_server || true
	uci -q delete dhcp.@dnsmasq[0].doh_backup_noresolv || true
	# RFC 6762: never leak .local queries upstream to DoH resolvers
	uci add_list dhcp.@dnsmasq[0].server='/local/'
else
	echo "WARNING: dhcp.@dnsmasq[0] missing; skipping dnsmasq baseline settings." >&2
fi

# Advertise router IPv4 DNS (Option 6) + NTP (Option 42) + IPv6 ULA RDNSS/DHCPv6
if uci -q get dhcp.lan >/dev/null 2>&1; then
	uci -q delete dhcp.lan.dhcp_option || true
	uci add_list dhcp.lan.dhcp_option="6,${LAN4}"
	uci add_list dhcp.lan.dhcp_option='42,0.0.0.0'
	uci -q delete dhcp.lan.dns || true
	uci add_list dhcp.lan.dns="${LAN6}"
	uci set dhcp.lan.ra='server'
	uci set dhcp.lan.dhcpv6='server'
	uci set dhcp.lan.ra_default='1'
	uci set dhcp.lan.ra_slaac='1'
	uci -q delete dhcp.lan.ra_flags || true
	uci add_list dhcp.lan.ra_flags='managed-config'
	uci add_list dhcp.lan.ra_flags='other-config'
else
	echo "WARNING: dhcp.lan missing; skipping DHCP LAN baseline settings." >&2
fi
uci commit dhcp 2>/dev/null || true

cat > /etc/hosts << EOF
127.0.0.1 localhost
::1 localhost ip6-localhost ip6-loopback
${LAN4} bpir3 bpir3.lan bpir3.local
${LAN6} bpir3 bpir3.lan bpir3.local
EOF

# 5. Firewall4: Enable MediaTek PPE Hardware Flow Offloading + PPPoE MSS Clamping (mtu_fix)
if uci -q get firewall.@defaults[0] >/dev/null 2>&1; then
	uci set firewall.@defaults[0].flow_offloading='1'
	uci set firewall.@defaults[0].flow_offloading_hw='1'
	for zone in $(uci show firewall 2>/dev/null | sed -n "s/^firewall\.\([^.]*\)\.name='wan'$/\1/p"); do
		uci set firewall.${zone}.mtu_fix='1'
	done
	# Allow SFP ONU (192.168.0.1) on sfp1/wan zone to sync time from local Chrony (UDP/123)
	uci -q delete firewall.sfp_onu_ntp || true
	uci set firewall.sfp_onu_ntp=rule
	uci set firewall.sfp_onu_ntp.name='Allow-SFP-ONU-NTP'
	uci set firewall.sfp_onu_ntp.src='wan'
	uci set firewall.sfp_onu_ntp.src_ip='192.168.0.1'
	uci set firewall.sfp_onu_ntp.dest_port='123'
	uci set firewall.sfp_onu_ntp.proto='udp'
	uci set firewall.sfp_onu_ntp.target='ACCEPT'
	# Allow SFP ONU (192.168.0.1) on sfp1/wan zone to stream UDP+JSONL telemetry & time sync to onud (UDP/4177)
	uci -q delete firewall.sfp_onu_mqtt || true
	uci -q delete firewall.sfp_onu_udp || true
	uci set firewall.sfp_onu_udp=rule
	uci set firewall.sfp_onu_udp.name='Allow-SFP-ONU-UDP'
	uci set firewall.sfp_onu_udp.src='wan'
	uci set firewall.sfp_onu_udp.src_ip='192.168.0.1'
	uci set firewall.sfp_onu_udp.dest_port='4177'
	uci set firewall.sfp_onu_udp.proto='udp'
	uci set firewall.sfp_onu_udp.target='ACCEPT'
	uci commit firewall
else
	echo "WARNING: firewall.@defaults[0] missing; skipping firewall baseline settings." >&2
fi

# 6. Enable irqbalance
if [ -f /etc/config/irqbalance ]; then
	uci set irqbalance.irqbalance.enabled='1'
	uci commit irqbalance
fi
