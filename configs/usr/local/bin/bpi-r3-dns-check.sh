#!/bin/sh
# Banana Pi BPI-R3 — DNS + DoH + DNSSEC + Cache Diagnostic Helper
set -e

echo "=== 1. Active https-dns-proxy DoH Instances ==="
ps w | grep https-dns-proxy | grep -v grep || echo "WARNING: https-dns-proxy not running!"
netstat -tulnp 2>/dev/null | grep -E ":(53|5053|5054|5055) " || true

echo ""
echo "=== 2. Direct Per-Upstream DoH Health Check (Cloudflare / Google / Quad9) ==="
for entry in "5053:Cloudflare" "5054:Google" "5055:Quad9"; do
	PORT=${entry%%:*}
	NAME=${entry#*:}
	OUT=$(dig +time=3 +tries=1 @127.0.0.1 -p "$PORT" +short openwrt.org A 2>&1 | head -n 1 || true)
	echo "  127.0.0.1:${PORT} (${NAME}): ${OUT:-FAILED}"
done

echo ""
echo "=== 3. Local DNS (dnsmasq-full) Resolution & DNSSEC AD Flag ==="
dig +time=3 +tries=1 @127.0.0.1 debian.org +dnssec | grep -E "status:|flags:|Query time:"
echo -n "  DNSSEC bogus domain (should be SERVFAIL): "
dig +time=3 +tries=1 @127.0.0.1 dnssec-failed.org | awk '/status:/{print $6}'

echo ""
echo "=== 4. Cache Latency Test (2nd query should be 0-1 ms) ==="
T1=$(dig +time=3 @127.0.0.1 openwrt.org | awk '/Query time:/{print $4" "$5}')
T2=$(dig +time=3 @127.0.0.1 openwrt.org | awk '/Query time:/{print $4" "$5}')
echo "  1st lookup: ${T1} | Cached lookup: ${T2}"

echo ""
echo "=== 5. Local Hostnames (IPv4 + IPv6) ==="
for h in bpir3 bpir3.lan bpir3.local; do
	echo -n "  ${h} -> "
	dig +time=2 @127.0.0.1 +short "$h" A "$h" AAAA | tr '\n' ' '
	echo ""
done

echo ""
echo "=== 6. Dnsmasq Cache Tuning ==="
uci show dhcp.@dnsmasq[0] | grep -E "cachesize|min_cache_ttl|max_cache_ttl|dnsforwardmax|allservers|proxydnssec|ednspacket_max|server="
