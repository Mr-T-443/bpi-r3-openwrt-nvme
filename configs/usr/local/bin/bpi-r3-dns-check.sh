#!/bin/sh
# Banana Pi BPI-R3 — DNS, DoH (https-dns-proxy), DNSSEC & mDNS (Avahi) Diagnostic Helper
set -e

echo "=== 1. Active DNS, DoH & mDNS Daemons ==="
ps w | grep -E "dnsmasq|https-dns-proxy|avahi-daemon" | grep -v grep || true
netstat -tulnp 2>/dev/null | grep -E ":(53|5053|5054|5353) " || true

echo ""
echo "=== 2. Public Resolution via dnsmasq-full -> https-dns-proxy (DoH) & DNSSEC ==="
dig +time=4 +tries=1 @127.0.0.1 openwrt.org +dnssec | grep -E "status:|flags:|Query time:"
echo -n "  DNSSEC bogus domain (should be SERVFAIL): "
dig +time=4 +tries=1 @127.0.0.1 dnssec-failed.org | awk '/status:/{gsub(/,/,"",$6); print $6}'

echo ""
echo "=== 3. Cache Latency Test (2nd query should be 0-1 ms) ==="
T1=$(dig +time=3 @127.0.0.1 openwrt.org | awk '/Query time:/{print $4" "$5}')
T2=$(dig +time=3 @127.0.0.1 openwrt.org | awk '/Query time:/{print $4" "$5}')
echo "  1st lookup: ${T1} | Cached lookup: ${T2}"

echo ""
echo "=== 4. Local Hostnames (.lan via dnsmasq-full) & mDNS (.local via Avahi) ==="
for h in bpir3 bpir3.lan; do
	echo -n "  ${h} -> "
	dig +time=2 @127.0.0.1 +short "$h" A "$h" AAAA | tr '\n' ' '
	echo ""
done
if command -v avahi-resolve >/dev/null 2>&1; then
	echo -n "  bpir3.local (IPv4 mDNS) -> "
	avahi-resolve -4 -n bpir3.local 2>/dev/null || echo "(no response)"
	echo -n "  bpir3.local (IPv6 mDNS) -> "
	avahi-resolve -6 -n bpir3.local 2>/dev/null || echo "(no response)"
fi

echo ""
echo "=== 5. UCI https-dns-proxy & DHCP/RDNSS Config ==="
uci show https-dns-proxy | grep -E "resolver_url|listen_port|force_dns|force_ip_family" || true
uci show dhcp.@dnsmasq[0] | grep -E "\.(port|noresolv|server|dnssec|domain|local)=" || true
uci show dhcp.lan | grep -E "dhcp_option|dns=|ra=|dhcpv6=" || true
