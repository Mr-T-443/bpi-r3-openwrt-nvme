# 03 — DNS, DNS-over-HTTPS (DoH) & Chrony NTS Time Server

## 1. High-Availability DNS + DoH Architecture
LAN clients query **`dnsmasq-full`** (`192.168.1.1:53` and `fdXX:...::1:53`), which caches answers in RAM (`10,000` entries) and forwards cache misses over loopback (`127.0.0.1`) to **3 independent anycast `https-dns-proxy` DoH instances**:

| Local Port | Provider | DoH Endpoint | Dual-Stack Bootstrap DNS | DSCP Mark |
|---|---|---|---|---|
| `127.0.0.1:5053` | **Cloudflare** | `https://cloudflare-dns.com/dns-query` | `1.1.1.1, 1.0.0.1, 2606:4700:4700::1111, ::1001` | `46` (EF) |
| `127.0.0.1:5054` | **Google** | `https://dns.google/dns-query` | `8.8.8.8, 8.8.4.4, 2001:4860:4860::8888, ::8844` | `46` (EF) |
| `127.0.0.1:5055` | **Quad9** | `https://dns.quad9.net/dns-query` | `9.9.9.9, 149.112.112.112, 2620:fe::fe, ::9` | `46` (EF) |

### Key Optimizations & Failover Guarantees
* **Zero Failover Stall (`allservers='1'`):** `dnsmasq-full` queries all 3 local HTTP/2 multiplexed DoH proxies in parallel on cache misses and immediately returns the fastest answer. If Cloudflare, Google, or Quad9 has a regional outage, LAN clients experience **0 ms failover delay**.
* **DNSSEC Without Cold-Boot Clock Deadlock (`proxydnssec='1'`):** All 3 DoH upstreams validate DNSSEC over TLS 1.3 and return `SERVFAIL` on forged signatures, while `dnsmasq-full` passes the `AD` (Authenticated Data) flag to clients. Because local RRSIG timestamp checks are deferred until the user opts in (after wiring the DS1307 RTC), cold boots without an RTC never deadlock NTP hostname resolution.
  * *Optional local validation once DS1307 RTC is wired:* `uci set dhcp.@dnsmasq[0].dnssec='1' && uci commit dhcp && /etc/init.d/dnsmasq restart`.
* **Accurate, Fast Caching:**
  * `cachesize='10000'` (~1 MB RAM, 10x OpenWrt default).
  * `min_cache_ttl='60'` (eliminates repetitive 5–30 s CDN thrashing without breaking failover like extreme 3600 s floors do).
  * `max_cache_ttl='86400'`, `nonegcache='0'`, `dnsforwardmax='500'`, `ednspacket_max='1232'`.
* **Zero Conntrack Overhead & QoS Priority:** `https-dns-proxy` injects `nftables` `notrack` rules for loopback ports `5053–5055` (`notrack_dns='1'`), marks outbound DoH packets with **DSCP 46 (EF)** so SQM CAKE prioritizes DNS during saturated downloads, keeps TLS/HTTP2 sockets warm (`max_idle_time='118'`), and detects dead upstream sockets in `10s` (`conn_loss_time='10'`).
* **Transparent LAN Enforcement (`force_dns='1'`):** Redirects rogue LAN UDP/TCP port 53 requests to `dnsmasq-full` and blocks external DoT (853) so IoT devices cannot bypass router DNS.
* **Local Hostname Resolution:** `bpir3`, `bpir3.lan`, and `bpir3.local` all resolve via both `dnsmasq` (`/etc/hosts`) and `avahi-daemon` (mDNS, `br-wan`/`pppoe-wan` denied) to both IPv4 (`192.168.1.1`) and permanent RFC 4193 IPv6 ULA (`fdXX:...::1`).

### Verification Command
```bash
bpi-r3-dns-check.sh
```
Confirm all 3 ports (`5053`, `5054`, `5055`) return an IP, `debian.org +dnssec` includes `ad` in flags, `dnssec-failed.org` returns `SERVFAIL`, and the 2nd lookup of `openwrt.org` takes `0–1 msec`.

---

## 2. Chrony NTS Time Server & DS1307 Hardware RTC
* **Config:** `/etc/chrony/chrony.conf` (36 live-verified Stratum 1/2 NTS peers + 15 India/Asia fallback servers, `clientloglimit 100000`, `ratelimit interval 3 burst 8`, `local stratum 8` outage holdover, `rtcsync`).
* **NVMe Persistence:** Drift file (`/etc/chrony/drift`) and NTS cookies (`/etc/chrony/nts/`) live on NVMe (zero eMMC wear).
* **LAN Distribution:** Serves UDP `123` on IPv4 & IPv6, advertised automatically via DHCPv4 Option 42 (`42,0.0.0.0`) and Avahi `_ntp._udp`.
* **DS1307 RTC Auto-Binding (`/etc/init.d/ds1307-rtc`, `START=11`):** Dynamically detects the hardware `i2c-mt65xx` bus (ignoring SFP1/SFP2 `i2c-gpio` buses), instantiates `ds1307` at `0x68`, enables the 1 Hz SQW output, and loads UTC time before `chronyd` starts.
* **Periodic Sync:** `/usr/local/bin/bpi-r3-rtc-sync.sh` writes Chrony-disciplined UTC time back to `/dev/rtc0` every 6 hours via cron (safely skips if no RTC is attached).
* **Outage-Aware Weekly Reboot:** `/usr/local/bin/bpi-r3-safe-reboot.sh` (Monday 6:00 AM IST) checks internet connectivity before rebooting. During an ISP/fiber outage, it automatically delays and rechecks every 5 minutes (up to 12 hours), waits 60 seconds for link stability once restored, verifies Chrony sync, touches `/etc/sysfixtime.stamp`, and only then reboots — preventing time loss while running without an RTC. Test anytime with `bpi-r3-safe-reboot.sh --check`.

### Verification Commands
```bash
chronyc tracking
chronyc sources -v | head -n 20
chronyc authdata | head -n 15
hwclock -r -u   # once DS1307 is wired
```
