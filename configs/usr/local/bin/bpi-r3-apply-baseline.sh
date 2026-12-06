#!/bin/sh
# Banana Pi BPI-R3 — Reusable Clean Baseline Configuration Script
# Executed automatically on first boot AND during bpi-r3-factory-reset.sh.
# IMPORTANT: Leaves network.wan / PPPoE completely untouched (default DHCP).
# IMPORTANT: If /usr/share/bpi-r3/root.shadow.hash was baked via ~/.bpi-r3-secrets,
#            restores only the root password hash without touching package system accounts.

set -e

# 0. Apply pre-baked root password hash (from private local build overlay, if present)
if [ -s /usr/share/bpi-r3/root.shadow.hash ] && [ -f /etc/shadow ]; then
	ROOT_HASH=$(tr -d '\r\n' < /usr/share/bpi-r3/root.shadow.hash)
	if [ -n "$ROOT_HASH" ]; then
		awk -F: -v OFS=: -v h="$ROOT_HASH" '$1 == "root" { $2 = h } { print }' /etc/shadow > /etc/shadow.bpi.tmp
		chmod 600 /etc/shadow.bpi.tmp
		mv -f /etc/shadow.bpi.tmp /etc/shadow
	fi
fi

# 1. Hostname, IST Timezone & Cron Log Level (disable busybox sysntpd since chronyd owns UDP/123)
uci set system.@system[0].hostname='bpir3'
uci set system.@system[0].zonename='Asia/Kolkata'
uci set system.@system[0].timezone='IST-5:30'
uci set system.@system[0].cronloglevel='7'
uci set system.ntp.enabled='0'
uci set system.ntp.enable_server='0'
uci commit system

# 2. Permanent RFC 4193 IPv6 ULA prefix + Packet Steering across all 4 CPU cores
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

# 3. DHCP + Local Registry (dnsmasq-full on port 5354; AdGuard Home owns port 53; Avahi owns mDNS 5353)
uci set dhcp.@dnsmasq[0].port='5354'
uci set dhcp.@dnsmasq[0].domain='lan'
uci set dhcp.@dnsmasq[0].local='/lan/'
uci set dhcp.@dnsmasq[0].expandhosts='1'
uci set dhcp.@dnsmasq[0].localise_queries='1'
uci set dhcp.@dnsmasq[0].rebind_protection='1'
uci set dhcp.@dnsmasq[0].rebind_localhost='1'
uci set dhcp.@dnsmasq[0].cachesize='1000'
uci set dhcp.@dnsmasq[0].noresolv='1'
uci set dhcp.@dnsmasq[0].allservers='0'
uci set dhcp.@dnsmasq[0].proxydnssec='0'
uci -q delete dhcp.@dnsmasq[0].server || true
uci -q delete dhcp.@dnsmasq[0].doh_server || true
uci -q delete dhcp.@dnsmasq[0].doh_backup_server || true
uci -q delete dhcp.@dnsmasq[0].doh_backup_noresolv || true

# Explicitly advertise router IPv4 (Option 6) + NTP (Option 42) + IPv6 ULA DNS (RDNSS/DHCPv6)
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
uci commit dhcp

# Local static hosts (IPv4 + IPv6 ULA) for non-mDNS IoT nodes & AdGuard Home hostsfile
cat > /etc/hosts << EOF
127.0.0.1 localhost
::1 localhost ip6-localhost ip6-loopback
${LAN4} bpir3 bpir3.lan bpir3.local
${LAN6} bpir3 bpir3.lan bpir3.local
EOF

# Ensure local router resolver uses AdGuard Home on loopback port 53
rm -f /etc/resolv.conf
cat > /etc/resolv.conf << 'EOF'
search lan
nameserver 127.0.0.1
nameserver ::1
EOF

# 4. Shared 'nas' group (GID 1000) & NVMe /srv directory tree (survives rootfs upgrades)
if ! grep -q '^nas:' /etc/group; then
	echo 'nas:x:1000:aria2,root' >> /etc/group
else
	for u in aria2 root; do
		if ! grep -qE "^nas:[^:]*:[^:]*:(.*,)?${u}(,|$)" /etc/group; then
			sed -i "s/^\(nas:[^:]*:[^:]*:\)$/\1${u}/; s/^\(nas:[^:]*:[^:]*:[^[:space:]]\+\)$/\1,${u}/" /etc/group
		fi
	done
fi

mkdir -p /srv/share /srv/downloads /srv/data/aria2 /srv/data/vnstat /srv/data/nlbwmon /srv/data/adguardhome \
         /etc/adguardhome /etc/chrony/nts /etc/mosquitto/data /etc/wireguard/peers /boot /root/.ssh /usr/share/bpi-r3
chmod 750 /root
chmod 700 /root/.ssh /etc/wireguard /etc/wireguard/peers /etc/adguardhome /srv/data/adguardhome
[ -f /root/.ssh/authorized_keys ] && chmod 600 /root/.ssh/authorized_keys
for k in /etc/ssh/ssh_host_*_key; do
	[ -f "$k" ] && chmod 600 "$k"
done
for k in /etc/ssh/ssh_host_*_key.pub; do
	[ -f "$k" ] && chmod 644 "$k"
done
[ -f /etc/samba/smbpasswd ] && chmod 600 /etc/samba/smbpasswd
[ -f /etc/samba/secrets.tdb ] && chmod 600 /etc/samba/secrets.tdb

chown root:nas /srv/share
chmod 2775 /srv/share
if grep -q '^aria2:' /etc/passwd; then
	chown -R aria2:nas /srv/downloads /srv/data/aria2
fi
chmod 2775 /srv/downloads
chmod 755 /srv/data/aria2 /srv/data/vnstat /srv/data/nlbwmon

if grep -q '^adguardhome:' /etc/passwd; then
	chown -R adguardhome:adguardhome /etc/adguardhome /srv/data/adguardhome
	[ -f /etc/adguardhome/adguardhome.yaml ] && chmod 600 /etc/adguardhome/adguardhome.yaml
fi
if grep -q '^chrony:' /etc/passwd; then
	chown -R chrony:chrony /etc/chrony/nts
	touch /etc/chrony/drift
	chown chrony:chrony /etc/chrony/drift
fi
if grep -q '^mosquitto:' /etc/passwd; then
	chown -R mosquitto:mosquitto /etc/mosquitto/data
	[ -f /etc/mosquitto/passwd ] && chown mosquitto:mosquitto /etc/mosquitto/passwd && chmod 600 /etc/mosquitto/passwd
fi

# Raise Mosquitto open-file limit to 4096 for IoT + WebSocket workloads
if [ -f /etc/init.d/mosquitto ] && ! grep -q 'limits nofile' /etc/init.d/mosquitto; then
	sed -i '/procd_set_param respawn/a\	procd_set_param limits nofile="4096 4096"' /etc/init.d/mosquitto
fi

# 5. Persist vnStat2 & nlbwmon databases on NVMe (/srv/data)
if [ -f /etc/vnstat.conf ]; then
	sed -i 's|^;*DatabaseDir .*|DatabaseDir "/srv/data/vnstat"|; s|^;*SaveInterval .*|SaveInterval 15|' /etc/vnstat.conf
fi
if [ -f /etc/config/vnstat ]; then
	uci -q delete vnstat.@vnstat[0].interface || true
	uci add_list vnstat.@vnstat[0].interface='br-lan'
	uci add_list vnstat.@vnstat[0].interface='br-wan'
	uci commit vnstat
fi
if [ -f /etc/config/nlbwmon ]; then
	uci set nlbwmon.@nlbwmon[0].database_directory='/srv/data/nlbwmon'
	uci set nlbwmon.@nlbwmon[0].commit_interval='1h'
	uci commit nlbwmon
fi

# 6. Auto-mount NVMe FAT32 boot partition (BPI-BOOT) at /boot for 1-step .itb upgrades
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

# 7. Firewall: Keep HW flow offloading OFF for SQM CAKE + enforce LAN DNS through AdGuard Home
uci set firewall.@defaults[0].flow_offloading='0'
uci set firewall.@defaults[0].flow_offloading_hw='0'

# Transparently intercept rogue LAN port 53 (IPv4 + IPv6) -> AdGuard Home (:53)
uci set firewall.adguard_dns_intercept=redirect
uci set firewall.adguard_dns_intercept.name='Intercept-LAN-DNS-to-AdGuardHome'
uci set firewall.adguard_dns_intercept.src='lan'
uci set firewall.adguard_dns_intercept.proto='tcp udp'
uci set firewall.adguard_dns_intercept.src_dport='53'
uci set firewall.adguard_dns_intercept.dest_port='53'
uci set firewall.adguard_dns_intercept.target='DNAT'
uci set firewall.adguard_dns_intercept.family='any'
uci set firewall.adguard_dns_intercept.reflection='0'

# Block LAN clients from bypassing AdGuard Home via external DoT/DoQ (port 853)
uci set firewall.block_lan_ext_dot=rule
uci set firewall.block_lan_ext_dot.name='Block-LAN-External-DoT-DoQ'
uci set firewall.block_lan_ext_dot.src='lan'
uci set firewall.block_lan_ext_dot.dest='wan'
uci set firewall.block_lan_ext_dot.proto='tcp udp'
uci set firewall.block_lan_ext_dot.dest_port='853'
uci set firewall.block_lan_ext_dot.target='REJECT'
uci commit firewall

# 8. Ensure LuCI ubus JSON-RPC endpoint is always active on uhttpd after any factory reset
if [ -f /etc/config/uhttpd ]; then
	uci set uhttpd.main.ubus_prefix='/ubus'
	uci commit uhttpd
fi

# 9. Keep optional/on-demand daemons disabled at boot until configured by user
for svc in sysntpd ubihealthd pbr ser2net cloudflared https-dns-proxy; do
	/etc/init.d/${svc} disable 2>/dev/null || true
	/etc/init.d/${svc} stop 2>/dev/null || true
done
if [ -f /etc/config/pbr ]; then
	uci set pbr.config.enabled='0'
	uci commit pbr
fi
if [ -f /etc/config/cloudflared ]; then
	uci set cloudflared.config.enabled='0'
	uci commit cloudflared
fi

# 10. Enable lean high-performance core services
for svc in ds1307-rtc bpi-r3-perf chronyd adguardhome dnsmasq irqbalance avahi-daemon mosquitto samba4 wsdd2 aria2 vnstat nlbwmon ttyd sshd cron; do
	/etc/init.d/${svc} enable 2>/dev/null || true
done
uci set irqbalance.irqbalance.enabled='1'
uci commit irqbalance
