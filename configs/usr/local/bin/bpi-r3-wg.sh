#!/bin/sh
# Banana Pi BPI-R3 — WireGuard Server & Client Manager (Dual-Stack, PPPoE-Safe MTU 1380)
# Usage:
#   bpi-r3-wg.sh status
#   bpi-r3-wg.sh server-init [listen_port:51820] [v4_cidr:10.66.0.1/24] [v6_cidr:fd66:66::1/64]
#   bpi-r3-wg.sh server-add-peer <name> <public_endpoint_host> [mode:full|lan]
#   bpi-r3-wg.sh client-import <name> <path/to/wg.conf> [route_all:0|1]
#   bpi-r3-wg.sh client-remove <name>

set -eu

WG_DIR="/etc/wireguard"
PEERS_DIR="${WG_DIR}/peers"
DEFAULT_MTU="1380"

mkdir -p "$WG_DIR" "$PEERS_DIR"
chmod 700 "$WG_DIR" "$PEERS_DIR"

cmd_status() {
	echo "=== Active WireGuard Interfaces ==="
	wg show 2>/dev/null || echo "No active WireGuard interfaces."
	echo ""
	echo "=== Configured UCI WireGuard Interfaces ==="
	uci show network 2>/dev/null | grep -E "proto='wireguard'|\.(listen_port|mtu|addresses)=" || echo "None configured."
	echo ""
	echo "=== Saved Peer Profiles (${PEERS_DIR}) ==="
	ls -lh "$PEERS_DIR" 2>/dev/null || true
}

cmd_server_init() {
	PORT="${1:-51820}"
	V4_CIDR="${2:-10.66.0.1/24}"
	V6_CIDR="${3:-fd66:66::1/64}"

	if [ ! -f "${WG_DIR}/server.key" ]; then
		umask 077
		wg genkey | tee "${WG_DIR}/server.key" | wg pubkey > "${WG_DIR}/server.pub"
		echo "Generated new WireGuard server keypair in ${WG_DIR}/server.{key,pub}"
	fi
	PRIVKEY=$(cat "${WG_DIR}/server.key")
	PUBKEY=$(cat "${WG_DIR}/server.pub")

	uci set network.wg0=interface
	uci set network.wg0.proto='wireguard'
	uci set network.wg0.private_key="$PRIVKEY"
	uci set network.wg0.listen_port="$PORT"
	uci set network.wg0.mtu="$DEFAULT_MTU"
	uci -q delete network.wg0.addresses || true
	uci add_list network.wg0.addresses="$V4_CIDR"
	uci add_list network.wg0.addresses="$V6_CIDR"
	uci commit network

	# Firewall zone 'wg_srv' -> allow LAN + WAN forwarding (WAN/PPPoE untouched)
	uci set firewall.wg_srv_zone=zone
	uci set firewall.wg_srv_zone.name='wg_srv'
	uci set firewall.wg_srv_zone.input='ACCEPT'
	uci set firewall.wg_srv_zone.output='ACCEPT'
	uci set firewall.wg_srv_zone.forward='ACCEPT'
	uci set firewall.wg_srv_zone.mtu_fix='1'
	uci -q delete firewall.wg_srv_zone.network || true
	uci add_list firewall.wg_srv_zone.network='wg0'

	uci set firewall.wg_srv_to_lan=forwarding
	uci set firewall.wg_srv_to_lan.src='wg_srv'
	uci set firewall.wg_srv_to_lan.dest='lan'

	uci set firewall.lan_to_wg_srv=forwarding
	uci set firewall.lan_to_wg_srv.src='lan'
	uci set firewall.lan_to_wg_srv.dest='wg_srv'

	uci set firewall.wg_srv_to_wan=forwarding
	uci set firewall.wg_srv_to_wan.src='wg_srv'
	uci set firewall.wg_srv_to_wan.dest='wan'

	uci set firewall.allow_wg_srv=rule
	uci set firewall.allow_wg_srv.name='Allow-WireGuard-Server'
	uci set firewall.allow_wg_srv.src='wan'
	uci set firewall.allow_wg_srv.proto='udp'
	uci set firewall.allow_wg_srv.dest_port="$PORT"
	uci set firewall.allow_wg_srv.target='ACCEPT'
	uci commit firewall

	/etc/init.d/network reload
	/etc/init.d/firewall reload
	echo "WireGuard server 'wg0' active on UDP/${PORT} (MTU ${DEFAULT_MTU}, ${V4_CIDR}, ${V6_CIDR})."
	echo "Server Public Key: ${PUBKEY}"
}

cmd_server_add_peer() {
	NAME="${1:?Specify peer name, e.g. phone}"
	ENDPOINT="${2:?Specify public hostname/DDNS or IP, e.g. home.example.com}"
	MODE="${3:-full}"

	[ -f "${WG_DIR}/server.pub" ] || { echo "ERROR: Run '$0 server-init' first."; exit 1; }
	SRV_PUB=$(cat "${WG_DIR}/server.pub")
	PORT=$(uci -q get network.wg0.listen_port || echo 51820)
	V4_NET=$(uci -q get network.wg0.addresses | awk '{print $1}' | cut -d/ -f1 | awk -F. '{print $1"."$2"."$3}')
	V6_NET=$(uci -q get network.wg0.addresses | awk '{print $2}' | sed 's/::.*/::/')

	# Pick next free host octet starting at .2
	NEXT=2
	while uci show network 2>/dev/null | grep -q "${V4_NET}.${NEXT}/32"; do
		NEXT=$((NEXT + 1))
	done
	PEER_V4="${V4_NET}.${NEXT}/32"
	PEER_V6="${V6_NET}${NEXT}/128"

	umask 077
	P_PRIV=$(wg genkey)
	P_PUB=$(echo "$P_PRIV" | wg pubkey)
	P_PSK=$(wg genpsk)

	SEC="wg0_${NAME}"
	uci -q delete "network.${SEC}" || true
	uci set "network.${SEC}=wireguard_wg0"
	uci set "network.${SEC}.description=${NAME}"
	uci set "network.${SEC}.public_key=${P_PUB}"
	uci set "network.${SEC}.preshared_key=${P_PSK}"
	uci set "network.${SEC}.route_allowed_ips=1"
	uci add_list "network.${SEC}.allowed_ips=${PEER_V4}"
	[ -n "$V6_NET" ] && uci add_list "network.${SEC}.allowed_ips=${PEER_V6}"
	uci commit network
	/etc/init.d/network reload

	if [ "$MODE" = "lan" ]; then
		ALLOWED="192.168.1.0/24, ${V4_NET}.0/24"
	else
		ALLOWED="0.0.0.0/0, ::/0"
	fi

	OUT="${PEERS_DIR}/${NAME}.conf"
	cat > "$OUT" << EOF
[Interface]
PrivateKey = ${P_PRIV}
Address = ${PEER_V4}${V6_NET:+, ${PEER_V6}}
DNS = ${V4_NET}.1
MTU = ${DEFAULT_MTU}

[Peer]
PublicKey = ${SRV_PUB}
PresharedKey = ${P_PSK}
Endpoint = ${ENDPOINT}:${PORT}
AllowedIPs = ${ALLOWED}
PersistentKeepalive = 25
EOF
	chmod 600 "$OUT"
	echo "Saved peer profile: ${OUT}"
	if command -v qrencode >/dev/null 2>&1; then
		echo ""
		qrencode -t ansiutf8 < "$OUT"
	fi
}

cmd_client_import() {
	NAME="${1:?Specify client profile name, e.g. proton}"
	CONF="${2:?Specify path to WireGuard .conf file}"
	ROUTE_ALL="${3:-0}"
	[ -r "$CONF" ] || { echo "ERROR: Cannot read $CONF"; exit 1; }

	IFACE="wg_${NAME}"
	PRIV=$(awk -F' *= *' '/^PrivateKey/{print $2; exit}' "$CONF" | tr -d '\r')
	ADDR=$(awk -F' *= *' '/^Address/{print $2; exit}' "$CONF" | tr -d '\r')
	PUB=$(awk -F' *= *' '/^PublicKey/{print $2; exit}' "$CONF" | tr -d '\r')
	PSK=$(awk -F' *= *' '/^PresharedKey/{print $2; exit}' "$CONF" | tr -d '\r')
	ENDP=$(awk -F' *= *' '/^Endpoint/{print $2; exit}' "$CONF" | tr -d '\r')
	EHOST=$(echo "$ENDP" | sed -E 's/^\[?([^]]+)\]?:[0-9]+$/\1/')
	EPORT=$(echo "$ENDP" | awk -F: '{print $NF}')

	uci set "network.${IFACE}=interface"
	uci set "network.${IFACE}.proto=wireguard"
	uci set "network.${IFACE}.private_key=${PRIV}"
	uci set "network.${IFACE}.mtu=${DEFAULT_MTU}"
	uci -q delete "network.${IFACE}.addresses" || true
	for a in $(echo "$ADDR" | tr ',' ' '); do
		uci add_list "network.${IFACE}.addresses=${a}"
	done

	PSEC="${IFACE}_peer"
	uci -q delete "network.${PSEC}" || true
	uci set "network.${PSEC}=wireguard_${IFACE}"
	uci set "network.${PSEC}.public_key=${PUB}"
	[ -n "$PSK" ] && uci set "network.${PSEC}.preshared_key=${PSK}"
	uci set "network.${PSEC}.endpoint_host=${EHOST}"
	uci set "network.${PSEC}.endpoint_port=${EPORT}"
	uci set "network.${PSEC}.persistent_keepalive=25"
	uci set "network.${PSEC}.route_allowed_ips=${ROUTE_ALL}"
	uci add_list "network.${PSEC}.allowed_ips=0.0.0.0/0"
	uci add_list "network.${PSEC}.allowed_ips=::/0"
	uci commit network

	# Dedicated VPN egress firewall zone with masquerading + MSS clamping
	ZSEC="wg_cli_${NAME}"
	uci set "firewall.${ZSEC}=zone"
	uci set "firewall.${ZSEC}.name=${ZSEC}"
	uci set "firewall.${ZSEC}.input=REJECT"
	uci set "firewall.${ZSEC}.output=ACCEPT"
	uci set "firewall.${ZSEC}.forward=REJECT"
	uci set "firewall.${ZSEC}.masq=1"
	uci set "firewall.${ZSEC}.mtu_fix=1"
	uci -q delete "firewall.${ZSEC}.network" || true
	uci add_list "firewall.${ZSEC}.network=${IFACE}"

	uci set "firewall.lan_to_${ZSEC}=forwarding"
	uci set "firewall.lan_to_${ZSEC}.src=lan"
	uci set "firewall.lan_to_${ZSEC}.dest=${ZSEC}"
	uci commit firewall

	/etc/init.d/network reload
	/etc/init.d/firewall reload
	echo "Imported WireGuard client '${IFACE}' (MTU ${DEFAULT_MTU}, route_allowed_ips=${ROUTE_ALL})."
	if [ "$ROUTE_ALL" = "0" ]; then
		echo "Tip: Use LuCI -> Services -> Policy Routing (pbr) to route specific LAN devices/domains via ${IFACE}."
	fi
}

cmd_client_remove() {
	NAME="${1:?Specify client profile name}"
	IFACE="wg_${NAME}"
	ZSEC="wg_cli_${NAME}"
	uci -q delete "network.${IFACE}" || true
	uci -q delete "network.${IFACE}_peer" || true
	uci -q delete "firewall.${ZSEC}" || true
	uci -q delete "firewall.lan_to_${ZSEC}" || true
	uci commit network
	uci commit firewall
	/etc/init.d/network reload
	/etc/init.d/firewall reload
	echo "Removed WireGuard client '${IFACE}'."
}

case "${1:-status}" in
	status)          cmd_status ;;
	server-init)     shift; cmd_server_init "$@" ;;
	server-add-peer) shift; cmd_server_add_peer "$@" ;;
	client-import)   shift; cmd_client_import "$@" ;;
	client-remove)   shift; cmd_client_remove "$@" ;;
	*)
		echo "Usage: $0 <status | server-init | server-add-peer | client-import | client-remove>"
		exit 1
		;;
esac
