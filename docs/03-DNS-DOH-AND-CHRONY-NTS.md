# 03 — AdGuard Home (DoH / DoT / DoQ), `dnsmasq-full` & Chrony NTS Time Server

## 1. High-Performance Dual-Stack DNS Architecture (`AdGuard Home 1.0.1` + `dnsmasq-full`)

LAN and WireGuard clients query **AdGuard Home** on port **`53`** (IPv4 `192.168.1.1` & IPv6 ULA `fd85:1a88:fe8e::1`). AdGuard Home handles ad/tracker blocking (`570,000+` curated rules), optimistic caching, per-client logs/stats, and encrypted upstream resolution over **DoH (HTTP/3 & HTTP/2)**, **DoT**, and **DoQ**. **`dnsmasq-full`** runs on port **`5354`** strictly for DHCPv4, DHCPv6/RA, `/etc/hosts`, and local `.lan` / PTR resolution (avoiding Avahi mDNS on UDP `5353`).

### Outbound Encrypted Upstreams (Configured in AGH Sidebar → `DNS`)
All public queries leave the BPI-R3 encrypted in **`parallel`** mode (**0 ms failover stall**):

| Provider | Configured Encrypted Endpoints | Protocol |
|---|---|---|
| **Cloudflare** | `h3://cloudflare-dns.com/dns-query`, `tls://one.one.one.one` | DoH3 (HTTP/3) + DoT |
| **Google** | `https://dns.google/dns-query`, `tls://dns.google` | DoH + DoT |
| **Quad9** | `quic://dns.quad9.net`, `https://dns.quad9.net/dns-query` | DoQ + DoH |
| **Fallback** | `https://unfiltered.adguard-dns.com/dns-query`, `tls://unfiltered.adguard-dns.com` | DoH + DoT |

* **Dual-Stack Bootstrap DNS:** `1.1.1.1`, `9.9.9.9`, `8.8.8.8`, `2606:4700:4700::1111`, `2620:fe::fe`, `2001:4860:4860::8888`.
* **Local & Reverse DNS (`dnsmasq-full:5354`):** `[/lan/]127.0.0.1:5354`, `[//]127.0.0.1:5354`, and `local_ptr_upstreams: ["127.0.0.1:5354"]` (`use_private_ptr_resolvers: true`) so `bpir3.lan` resolves locally and AdGuard Home shows LAN device names instead of raw IPs.
* **No DNS Loops:** `dnsmasq-full` has `noresolv='1'` and **zero** upstream `server=` entries, so it only answers local/DHCP records.

### Outbound Encrypted DNS vs. Inbound `Protocols → Encrypted DNS`
In AdGuard Home `1.0.1`, there are two separate places for encryption:
1. **`DNS` (Outbound — Already Active):** Encrypts all queries from your BPI-R3 to Cloudflare, Google, and Quad9 using DoH/DoH3, DoT, and DoQ.
2. **`Protocols → Encryption → Encrypted DNS` (Inbound — Optional):** Controls whether *client devices* connect to the router itself over HTTPS/DoH (`:8443`), DoT (`:853`), or DoQ (`:853`). Because mobile OSes and browsers reject self-signed certs for DoT/DoH, enabling inbound encrypted DNS requires a trusted TLS certificate (e.g., Let's Encrypt via `acme.sh` + Cloudflare DNS-01 on a domain you own). On your private wired/Wi-Fi LAN, plain LAN port `53` → encrypted outbound DoH/DoT/DoQ already encrypts everything leaving your home.

### Caching, DNSSEC, Filtering & Firewall Enforcement
* **Caching & DNSSEC:** `cache_size: 16777216` (`16 MiB` RAM), `cache_ttl_min: 60`, `cache_ttl_max: 86400`, **`cache_optimistic: true`** (`<1 ms` cached answers with background refresh), `enable_dnssec: true` (upstream DNSSEC validation + `AD` pass-through with zero cold-boot clock deadlock).
* **Curated Blocklists (`570,000+` rules):** `AdGuard DNS filter`, `HaGeZi Multi PRO`, `HaGeZi Threat Intelligence Feeds Mini`, plus Firefox (`use-application-dns.net`) and iCloud Private Relay (`mask.icloud.com`, `mask-h2.icloud.com`) canary rules.
* **NVMe Persistence & Sandboxing (`/etc/config/adguardhome`):** Runs unprivileged (`adguardhome:adguardhome`) inside OpenWrt's `procd` jail (`CAP_NET_BIND_SERVICE` + `CAP_NET_RAW`), with `work_dir='/srv/data/adguardhome'` persisted on NVMe (`7d` query log, `30d` stats).
* **DHCP & Firewall Safeguards:**
  * `dhcp.lan.dhcp_option` explicitly advertises **`6,192.168.1.1`** (DNS) and **`42,0.0.0.0`** (Chrony NTP), plus `dhcp.lan.dns='<ULA>::1'` for IPv6 RDNSS/DHCPv6.
  * `firewall4` transparently DNAT-redirects rogue LAN IPv4/IPv6 port `53` traffic to AdGuard Home (`:53`), rejects outbound LAN→WAN port `853` (TCP/UDP), and blocks WAN access to ports `53` and `8080`.
  * `90-dscp-qos.nft` marks outbound DNS/DoT/DoQ (`tcp/udp 53, 853`) as **DSCP EF** for SQM CAKE `diffserv4`.

### Web UI Access & Setting Credentials Locally
* **Admin Dashboard:** `http://bpir3.lan:8080` (or `http://192.168.1.1:8080`, LAN only).
* **Password Management (Never Commit Hashes to Git):** `configs/etc/adguardhome/adguardhome.yaml` keeps `users: []`. Set/change bcrypt hashes locally on `bpir3` (supports one or more admin accounts in `users:`).

### Verification Command
```bash
bpi-r3-dns-check.sh
```
Confirm `AdGuardHome` owns `:53` and `:8080`, `dnsmasq` owns `:5354`, `avahi-daemon` owns `:5353`, `debian.org +dnssec` returns `ad`, `dnssec-failed.org` returns `SERVFAIL`, `doubleclick.net` returns `0.0.0.0` (IPv4) and `::` (IPv6), and `bpir3`/`bpir3.lan`/`bpir3.local` resolve to IPv4 + IPv6 ULA.

---

## 2. Chrony NTS Time Server & DS1307 / DS3231 Hardware RTC
* **Config:** `/etc/chrony/chrony.conf` (36 live-verified Stratum 1/2 NTS peers + 15 India/Asia fallback servers, `clientloglimit 100000`, `ratelimit interval 3 burst 8`, `local stratum 8` outage holdover, `rtcsync`).
* **NVMe Persistence:** Drift file (`/etc/chrony/drift`) and NTS cookies (`/etc/chrony/nts/`) live on NVMe (zero eMMC wear).
* **LAN Distribution:** Serves UDP `123` on IPv4 & IPv6, advertised automatically via DHCPv4 Option 42 (`42,0.0.0.0`) and Avahi `_ntp._udp`.
* **RTC Auto-Binding (`/etc/init.d/ds1307-rtc`, `START=11`):** Dynamically detects the hardware `i2c-mt65xx` bus, safely skips if no RTC is attached, and supports upgrading to a native 3.3V DS3231 (`docs/05`).
* **Outage-Aware Weekly Reboot:** `/usr/local/bin/bpi-r3-safe-reboot.sh` (Monday 6:00 AM IST) checks internet connectivity before rebooting. During an ISP/fiber outage, it automatically delays and rechecks every 5 minutes (up to 12 hours), waits 60 seconds for link stability once restored, verifies Chrony sync, touches `/etc/sysfixtime.stamp`, and only then reboots — preventing time loss while running without an RTC. Test anytime with `bpi-r3-safe-reboot.sh --check`.

### Verification Commands
```bash
chronyc tracking
chronyc sources -v | head -n 20
chronyc authdata | head -n 15
hwclock -r -u   # once an RTC is wired
```
