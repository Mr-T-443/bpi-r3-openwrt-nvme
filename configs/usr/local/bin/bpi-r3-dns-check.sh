#!/bin/sh
# Banana Pi BPI-R3 — AdGuard Home (Port 53, DoH/DoT/DoQ) + dnsmasq-full (Port 5354) Diagnostic Helper
set -e

echo "=== 1. Active DNS Daemons & Listeners ==="
ps w | grep -E "AdGuardHome|dnsmasq" | grep -v grep || true
netstat -tulnp 2>/dev/null | grep -E ":(53|5354|8080) " || true

echo ""
echo "=== 2. AdGuard Home Public Resolution, DNSSEC AD Flag & Bogus Rejection ==="
dig +time=4 +tries=1 @127.0.0.1 debian.org +dnssec | grep -E "status:|flags:|Query time:"
echo -n "  DNSSEC bogus domain (should be SERVFAIL): "
dig +time=4 +tries=1 @127.0.0.1 dnssec-failed.org | awk '/status:/{gsub(/,/,"",$6); print $6}'

echo ""
echo "=== 3. Ad Blocking & Canary Enforcement Check ==="
echo -n "  doubleclick.net (should be 0.0.0.0): "
dig +time=3 +tries=1 @127.0.0.1 +short doubleclick.net A | tr '\n' ' '; echo ""
echo -n "  use-application-dns.net (Firefox DoH canary, should be NXDOMAIN): "
dig +time=3 +tries=1 @127.0.0.1 use-application-dns.net A | awk '/status:/{gsub(/,/,"",$6); print $6}'

echo ""
echo "=== 4. Cache Latency Test (2nd query should be 0-1 ms) ==="
T1=$(dig +time=3 @127.0.0.1 openwrt.org | awk '/Query time:/{print $4" "$5}')
T2=$(dig +time=3 @127.0.0.1 openwrt.org | awk '/Query time:/{print $4" "$5}')
echo "  1st lookup: ${T1} | Cached lookup: ${T2}"

echo ""
echo "=== 5. Local Hostnames via AGH -> dnsmasq-full:5354 (IPv4 + IPv6) ==="
for h in bpir3 bpir3.lan bpir3.local; do
	echo -n "  ${h} -> "
	dig +time=2 @127.0.0.1 +short "$h" A "$h" AAAA | tr '\n' ' '
	echo ""
done

echo ""
echo "=== 6. DHCP Option 6 (DNS) & Option 42 (NTP) + Local dnsmasq Port ==="
uci show dhcp.@dnsmasq[0] | grep -E "\.(port|noresolv|cachesize|domain|local)="
uci show dhcp.lan | grep -E "dhcp_option|dns="

echo ""
echo "=== 7. AdGuard Home RAM & Persistent NVMe Work Dir ==="
ps w | awk '/\/usr\/bin\/AdGuardHome/ && !/awk/{print "  PID="$1" VSZ="$3"KB"}'
du -sh /srv/data/adguardhome 2>/dev/null || true
