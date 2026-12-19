#!/bin/sh
# Banana Pi BPI-R3 — Reproducible Dual-Server WireGuard Provisioner (wg_home + wg_game)
# Zero secrets stored in image: generates fresh Curve25519 keys & PSKs locally on the router.
#
# Profiles:
#   - wg_home (UDP 51820, 172.26.10.1/24 + <ULA>:10::1/64, MTU 1380):
#       Placed in 'lan' zone (full LAN, .lan DNS via DoH, Samba, MQTT, siproxd VoIP,
#       and dual-stack IPv4 + scoped NAT66 IPv6 internet).
#   - wg_game (UDP 51821, 172.26.20.1/24 + <ULA>:20::1/64, MTU 1380):
#       Isolated 'wg_game' zone (input=DROP, forward=DROP, zero router/LAN/WAN access).
#       Allows ONLY game-server ports to LAN (7 Days to Die + Minecraft Java/Bedrock).
#
# Usage:
#   bpi-r3-wg-setup.sh [--endpoint <ddns-or-ip>] [--game-ip <lan-host-ip>]
#   bpi-r3-wg-setup.sh --qr <home_phone|home_desktop|game_friend1|game_friend2>

set -eu

ENDPOINT=""
GAME_IP=""
QR_PROFILE=""

while [ "$#" -gt 0 ]; do
	case "$1" in
		--endpoint) ENDPOINT="${2:?Missing --endpoint value}"; shift 2 ;;
		--game-ip)  GAME_IP="${2:?Missing --game-ip value}"; shift 2 ;;
		--qr)       QR_PROFILE="${2:?Missing --qr profile}"; shift 2 ;;
		-h|--help)
			echo "Usage: $0 [--endpoint <host-or-ip>] [--game-ip <lan-ip>] | --qr <profile>"
			exit 0
			;;
		*) echo "ERROR: Unknown argument '$1'" >&2; exit 1 ;;
	esac
done

if [ -n "$QR_PROFILE" ]; then
	CONF="/etc/wireguard/clients/${QR_PROFILE}.conf"
	[ -f "$CONF" ] || { echo "ERROR: $CONF not found. Run $0 first." >&2; exit 1; }
	exec qrencode -t ansiutf8 < "$CONF"
fi

command -v wg >/dev/null 2>&1 || { echo "ERROR: wireguard-tools (wg) not installed." >&2; exit 1; }

umask 077
mkdir -p /etc/wireguard/keys /etc/wireguard/clients
chmod 700 /etc/wireguard /etc/wireguard/keys /etc/wireguard/clients

gen_pair() {
	if [ ! -f "/etc/wireguard/keys/${1}.key" ]; then
		wg genkey > "/etc/wireguard/keys/${1}.key"
		wg pubkey < "/etc/wireguard/keys/${1}.key" > "/etc/wireguard/keys/${1}.pub"
	fi
}
gen_psk() {
	[ -f "/etc/wireguard/keys/${1}.psk" ] || wg genpsk > "/etc/wireguard/keys/${1}.psk"
}

gen_pair wg_home_srv
gen_pair wg_game_srv
for p in home_phone home_desktop game_friend1 game_friend2; do
	gen_pair "$p"
	gen_psk "$p"
done

if [ -z "$ENDPOINT" ]; then
	ENDPOINT="$(ifstatus wan 2>/dev/null | jsonfilter -e '@["ipv4-address"][0].address' 2>/dev/null || true)"
	[ -n "$ENDPOINT" ] || ENDPOINT="YOUR_DDNS_OR_WAN_IP"
fi

ULA="$(uci -q get network.globals.ula_prefix || echo 'fd00:bpi:r3::/48')"
ULA_BASE="$(echo "$ULA" | sed 's|::/.*||')"
LAN_CIDR="192.168.1.0/24"
GAME_ALLOWED="${LAN_CIDR}"
[ -n "$GAME_IP" ] && GAME_ALLOWED="${GAME_IP}/32"

for sec in wg_home wg_game wg_home_phone wg_home_desktop wg_game_friend1 wg_game_friend2; do
	uci -q delete "network.${sec}" || true
done

# wg_home: Full LAN + Dual-Stack Internet (UDP 51820, MTU 1380)
uci set network.wg_home='interface'
uci set network.wg_home.proto='wireguard'
uci set network.wg_home.private_key="$(cat /etc/wireguard/keys/wg_home_srv.key)"
uci set network.wg_home.listen_port='51820'
uci set network.wg_home.mtu='1380'
uci add_list network.wg_home.addresses='172.26.10.1/24'
uci add_list network.wg_home.addresses="${ULA_BASE}:10::1/64"

add_peer() {
	local iface="$1" sec="$2" desc="$3" keyname="$4" ip4="$5" ip6="$6"
	uci set "network.${sec}=wireguard_${iface}"
	uci set "network.${sec}.description=${desc}"
	uci set "network.${sec}.public_key=$(cat "/etc/wireguard/keys/${keyname}.pub")"
	uci set "network.${sec}.preshared_key=$(cat "/etc/wireguard/keys/${keyname}.psk")"
	uci add_list "network.${sec}.allowed_ips=${ip4}/32"
	uci add_list "network.${sec}.allowed_ips=${ip6}/128"
	uci set "network.${sec}.route_allowed_ips=1"
	uci set "network.${sec}.persistent_keepalive=25"
}

add_peer wg_home wg_home_phone   'HomeServer - Phone'   home_phone   172.26.10.2 "${ULA_BASE}:10::2"
add_peer wg_home wg_home_desktop 'HomeServer - Desktop' home_desktop 172.26.10.3 "${ULA_BASE}:10::3"

# wg_game: Strictly Isolated GameServer VPN (UDP 51821, MTU 1380)
uci set network.wg_game='interface'
uci set network.wg_game.proto='wireguard'
uci set network.wg_game.private_key="$(cat /etc/wireguard/keys/wg_game_srv.key)"
uci set network.wg_game.listen_port='51821'
uci set network.wg_game.mtu='1380'
uci add_list network.wg_game.addresses='172.26.20.1/24'
uci add_list network.wg_game.addresses="${ULA_BASE}:20::1/64"

add_peer wg_game wg_game_friend1 'GameServer - Friend 1' game_friend1 172.26.20.2 "${ULA_BASE}:20::2"
add_peer wg_game wg_game_friend2 'GameServer - Friend 2' game_friend2 172.26.20.3 "${ULA_BASE}:20::3"
uci commit network

# Firewall: wg_home inside lan zone + scoped NAT66 for wg_home ULA only
uci -q del_list firewall.@zone[0].network='wg_home' || true
uci add_list firewall.@zone[0].network='wg_home'
uci set firewall.@zone[0].mtu_fix='1'

for sec in wg_home_nat66 allow_wg_home allow_wg_game wg_game wg_game_7d2d_tcp wg_game_7d2d_udp wg_game_mc_java wg_game_mc_bedrock; do
	uci -q delete "firewall.${sec}" || true
done

uci set firewall.wg_home_nat66='nat'
uci set firewall.wg_home_nat66.name='NAT66-WG-Home-ULA'
uci set firewall.wg_home_nat66.family='ipv6'
uci set firewall.wg_home_nat66.src='wan'
uci set firewall.wg_home_nat66.src_ip="${ULA_BASE}:10::/64"
uci set firewall.wg_home_nat66.proto='all'
uci set firewall.wg_home_nat66.target='MASQUERADE'

uci set firewall.allow_wg_home='rule'
uci set firewall.allow_wg_home.name='Allow-WG-Home-51820'
uci set firewall.allow_wg_home.src='wan'
uci set firewall.allow_wg_home.proto='udp'
uci set firewall.allow_wg_home.dest_port='51820'
uci set firewall.allow_wg_home.target='ACCEPT'

uci set firewall.allow_wg_game='rule'
uci set firewall.allow_wg_game.name='Allow-WG-Game-51821'
uci set firewall.allow_wg_game.src='wan'
uci set firewall.allow_wg_game.proto='udp'
uci set firewall.allow_wg_game.dest_port='51821'
uci set firewall.allow_wg_game.target='ACCEPT'

uci set firewall.wg_game='zone'
uci set firewall.wg_game.name='wg_game'
uci set firewall.wg_game.network='wg_game'
uci set firewall.wg_game.input='DROP'
uci set firewall.wg_game.output='ACCEPT'
uci set firewall.wg_game.forward='DROP'
uci set firewall.wg_game.mtu_fix='1'

add_game_rule() {
	local sec="$1" name="$2" proto="$3" dport="$4"
	uci set "firewall.${sec}=rule"
	uci set "firewall.${sec}.name=${name}"
	uci set "firewall.${sec}.src=wg_game"
	uci set "firewall.${sec}.dest=lan"
	uci set "firewall.${sec}.proto=${proto}"
	uci set "firewall.${sec}.dest_port=${dport}"
	[ -n "$GAME_IP" ] && uci set "firewall.${sec}.dest_ip=${GAME_IP}"
	uci set "firewall.${sec}.target=ACCEPT"
}

add_game_rule wg_game_7d2d_tcp   'Allow-WG-Game-7D2D-TCP'          'tcp'     '26900'
add_game_rule wg_game_7d2d_udp   'Allow-WG-Game-7D2D-UDP'          'udp'     '26900-26903'
add_game_rule wg_game_mc_java    'Allow-WG-Game-Minecraft-Java'    'tcp udp' '25565'
add_game_rule wg_game_mc_bedrock 'Allow-WG-Game-Minecraft-Bedrock' 'udp'     '19132-19133'
uci commit firewall

HOME_PUB="$(cat /etc/wireguard/keys/wg_home_srv.pub)"
GAME_PUB="$(cat /etc/wireguard/keys/wg_game_srv.pub)"

write_home_client() {
	cat > "/etc/wireguard/clients/${1}.conf" <<CEOF
# HomeServer Profile (${1}) — Full LAN + Dual-Stack IPv4/IPv6 Internet
[Interface]
PrivateKey = $(cat "/etc/wireguard/keys/${1}.key")
Address = ${2}/32, ${3}/128
DNS = 172.26.10.1, ${ULA_BASE}:10::1
MTU = 1380

[Peer]
PublicKey = ${HOME_PUB}
PresharedKey = $(cat "/etc/wireguard/keys/${1}.psk")
Endpoint = ${ENDPOINT}:51820
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
CEOF
	chmod 600 "/etc/wireguard/clients/${1}.conf"
}

write_game_client() {
	cat > "/etc/wireguard/clients/${1}.conf" <<CEOF
# GameServer Profile (${1}) — Strictly Restricted Split-Tunnel (7D2D & Minecraft ONLY)
[Interface]
PrivateKey = $(cat "/etc/wireguard/keys/${1}.key")
Address = ${2}/32, ${3}/128
MTU = 1380

[Peer]
PublicKey = ${GAME_PUB}
PresharedKey = $(cat "/etc/wireguard/keys/${1}.psk")
Endpoint = ${ENDPOINT}:51821
AllowedIPs = ${GAME_ALLOWED}, 172.26.20.0/24, ${ULA_BASE}:20::/64
PersistentKeepalive = 25
CEOF
	chmod 600 "/etc/wireguard/clients/${1}.conf"
}

write_home_client home_phone   172.26.10.2 "${ULA_BASE}:10::2"
write_home_client home_desktop 172.26.10.3 "${ULA_BASE}:10::3"
write_game_client game_friend1 172.26.20.2 "${ULA_BASE}:20::2"
write_game_client game_friend2 172.26.20.3 "${ULA_BASE}:20::3"

/etc/init.d/network reload
/etc/init.d/firewall restart
/etc/init.d/dnsmasq restart
echo "WireGuard dual-server setup complete (Endpoint=${ENDPOINT})."
echo "Show QR codes with: $0 --qr home_phone | --qr game_friend1"
