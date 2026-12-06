#!/bin/sh
# Banana Pi BPI-R3 — Reusable Clean Baseline Configuration Script
# Executed automatically on first boot AND during bpi-r3-factory-reset.sh.
# IMPORTANT: Leaves network.wan / PPPoE completely untouched (default DHCP).
# IMPORTANT: Does NOT create Samba credentials — user creates them manually.

set -e

# 1. Hostname & IST Timezone (disable busybox sysntpd since chronyd owns UDP/123)
uci set system.@system[0].hostname='bpir3'
uci set system.@system[0].zonename='Asia/Kolkata'
uci set system.@system[0].timezone='IST-5:30'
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

# 3. High-Performance DNS (dnsmasq-full) + 3-Upstream DoH Failover + Local DNS/IPv6 RA
uci set dhcp.@dnsmasq[0].domain='lan'
uci set dhcp.@dnsmasq[0].local='/lan/'
uci set dhcp.@dnsmasq[0].expandhosts='1'
uci set dhcp.@dnsmasq[0].localise_queries='1'
uci set dhcp.@dnsmasq[0].rebind_protection='1'
uci set dhcp.@dnsmasq[0].rebind_localhost='1'
uci set dhcp.@dnsmasq[0].cachesize='10000'
uci set dhcp.@dnsmasq[0].min_cache_ttl='60'
uci set dhcp.@dnsmasq[0].max_cache_ttl='86400'
uci set dhcp.@dnsmasq[0].nonegcache='0'
uci set dhcp.@dnsmasq[0].dnsforwardmax='500'
uci set dhcp.@dnsmasq[0].ednspacket_max='1232'
uci set dhcp.@dnsmasq[0].allservers='1'
uci set dhcp.@dnsmasq[0].proxydnssec='1'
uci set dhcp.@dnsmasq[0].noresolv='1'

uci -q delete dhcp.lan.dhcp_option || true
uci add_list dhcp.lan.dhcp_option='42,0.0.0.0'
uci set dhcp.lan.ra='server'
uci set dhcp.lan.dhcpv6='server'
uci set dhcp.lan.ra_default='1'
uci set dhcp.lan.ra_slaac='1'
uci -q delete dhcp.lan.ra_flags || true
uci add_list dhcp.lan.ra_flags='managed-config'
uci add_list dhcp.lan.ra_flags='other-config'
uci commit dhcp

# Local static hosts (IPv4 + IPv6 ULA) for non-mDNS IoT nodes
LAN4=$(uci -q get network.lan.ipaddr | cut -d/ -f1)
[ -z "$LAN4" ] && LAN4='192.168.1.1'
LAN6=$(echo "$ULA" | sed 's|::/.*|::1|')
cat > /etc/hosts << EOF
127.0.0.1 localhost
::1 localhost ip6-localhost ip6-loopback
${LAN4} bpir3 bpir3.lan bpir3.local
${LAN6} bpir3 bpir3.lan bpir3.local
EOF

# 4. Shared 'nas' group (GID 1000) & NVMe /srv directory tree (survives rootfs upgrades)
if ! grep -q '^nas:' /etc/group; then
	echo 'nas:x:1000:aria2' >> /etc/group
elif ! grep -q '^nas:.*aria2' /etc/group; then
	sed -i 's/^\(nas:[^:]*:[^:]*:\)$/\1aria2/; s/^\(nas:[^:]*:[^:]*:[^[:space:]]\+\)$/\1,aria2/' /etc/group
fi

mkdir -p /srv/share /srv/downloads /srv/data/aria2 /srv/data/vnstat /srv/data/nlbwmon \
         /etc/chrony/nts /etc/mosquitto/data /etc/wireguard/peers /boot /root/.ssh /usr/share/bpi-r3
chmod 750 /root
chmod 700 /root/.ssh /etc/wireguard /etc/wireguard/peers
[ -f /root/.ssh/authorized_keys ] && chmod 600 /root/.ssh/authorized_keys

chown root:nas /srv/share
chmod 2775 /srv/share
if grep -q '^aria2:' /etc/passwd; then
	chown -R aria2:nas /srv/downloads /srv/data/aria2
fi
chmod 2775 /srv/downloads
chmod 755 /srv/data/aria2 /srv/data/vnstat /srv/data/nlbwmon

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

# 7. Keep HW flow offloading OFF so SQM CAKE shapes accurately when enabled
uci set firewall.@defaults[0].flow_offloading='0'
uci set firewall.@defaults[0].flow_offloading_hw='0'
uci commit firewall

# 8. Ensure LuCI ubus JSON-RPC endpoint is always active on uhttpd after any factory reset
if [ -f /etc/config/uhttpd ]; then
	uci set uhttpd.main.ubus_prefix='/ubus'
	uci commit uhttpd
fi

# 9. Disable unused/conflicting services; keep PBR & ser2net off until user explicitly needs them
for svc in sysntpd ubihealthd pbr ser2net; do
	/etc/init.d/${svc} disable 2>/dev/null || true
	/etc/init.d/${svc} stop 2>/dev/null || true
done
if [ -f /etc/config/pbr ]; then
	uci set pbr.config.enabled='0'
	uci commit pbr
fi

# 10. Enable lean high-performance core services
for svc in ds1307-rtc bpi-r3-perf chronyd https-dns-proxy irqbalance avahi-daemon mosquitto samba4 wsdd2 aria2 vnstat nlbwmon sshd cron; do
	/etc/init.d/${svc} enable 2>/dev/null || true
done
uci set irqbalance.irqbalance.enabled='1'
uci commit irqbalance
