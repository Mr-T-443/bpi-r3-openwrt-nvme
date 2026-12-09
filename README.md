# Banana Pi BPI-R3 Native NVMe OpenWrt 25.12.6 Stable — Firmware Project

Self-contained, reproducible three-layer custom OpenWrt **v25.12.6 Stable** (`Linux 6.12`, `apk`, `openwrt-25.12` stable feeds) firmware project for the **Banana Pi BPI-R3** (`MT7986A`) booting **100% natively off an M.2 NVMe SSD** (`500 GB WD Blue SN550`):

* **Zero eMMC/NAND runtime wear:** eMMC is read-only at cold boot via Frank-W NVMe U-Boot; `/` and `/boot` run natively on NVMe.
* **Performance & Hardening Compiler Flags:** Compiled with `-O2 -pipe -mcpu=cortex-a53+crc+crypto`, `OPENSSL_OPTIMIZE_SPEED`, `ZLIB_OPTIMIZE_SPEED`, `-O2` kernel (`CC_OPTIMIZE_FOR_PERFORMANCE`), `STACKPROTECTOR_STRONG` (userspace + kernel), `FORTIFY_SOURCE=2`, Full `RELRO`, `INIT_STACK_ALL_ZERO`, `HARDENED_USERCOPY`, and `PANIC_ON_OOPS` (`5s` auto-reboot).
* **Zero power-saving throttling:** CPU performance governor, PCIe ASPM performance, NVMe APST off, USB autosuspend off, Ethernet EEE off, NVMe `none` scheduler.
* **Full OpenSSH (`server`, `client`, `sftp-server`):** Zero Dropbear; pre-authenticated via private local `~/.bpi-r3-secrets/` overlay at build time.
* **AdGuard Home `1.0.1` + `dnsmasq-full` (`:5354`):** Parallel DoH3/DoH/DoT/DoQ upstreams (Cloudflare, Google, Quad9), DNSSEC validation, optimistic caching, `512 MiB` Go `GOMEMLIMIT`, per-client logs, Web UI `:8080`, persistent `/srv/data/adguardhome` (zero `https-dns-proxy`).
* **High-performance Samba4 NAS:** `io_uring` + `sendfile` + `splice`, dual-stack IPv4/IPv6 on `br-lan`, `wsdd2` + Avahi `_smb._tcp`, Windows & Linux client scripts.
* **Chrony NTS Time Server:** Optional DS1307/DS3231 RTC + outage-aware Monday reboot.
* **IoT-optimized Mosquitto:** Dual-stack TCP `1883` + WebSockets `9001` + strict authentication + NVMe persistence.
* **Lean Production Services:** WireGuard VPN + PBR, SQM CAKE + BBR, Aria2 + AriaNg, Wake-on-LAN (`etherwake` + `luci-app-wol`), `nlbwmon`, `vnstat2`, `cloudflared`, `ser2net`, `ttyd` (`@lan`), `btop`, and `ncdu`. Zero `collectd`/`rrdtool` and zero Wi-Fi stack bloat.

> **Security & Network Safety:** WAN/PPPoE is left untouched on default DHCP. All passwords, hashes, and private keys live strictly outside Git in `/home/shuhaib/.bpi-r3-secrets/` (`chmod 700`) and are merged only at compile time.

---

## Three-Layer Reproducible Build

```bash
# Fresh clean build of v25.12.6 with local ~/.bpi-r3-secrets/ overlay + automated audit
./scripts/build-firmware.sh --tag v25.12.6 --clean-worktree

# Upgrade to a future stable OpenWrt release (e.g. v25.12.7)
./scripts/build-firmware.sh --tag v25.12.7 --clean-worktree

# Public / sanitized build without private credentials
./scripts/build-firmware.sh --no-secrets
```

Artifacts and SHA-256 manifests are written to `releases/<tag>-<timestamp>/` (symlinked at `releases/latest`) and automatically verified by `scripts/audit-image.sh`.

---

## Automated GitHub Actions Releases

`.github/workflows/release-firmware.yml` checks upstream OpenWrt daily (`04:00 UTC`) via `scripts/check-openwrt-release.sh`:
* Tracks **stable releases only** (`vX.Y.Z` — ignores `SNAPSHOT` and `-rc*` tags).
* Skips automatically if a GitHub Release already exists for the latest stable tag (zero duplicate builds).
* Compiles sanitized public images (`--ci` / `--no-secrets`), enforces `scripts/audit-image.sh --expect-no-secrets` as a hard gate, and publishes verified artifacts + `SHA256SUMS` under GitHub Releases.
* Supports manual `workflow_dispatch` runs with optional `tag`, `force_rebuild`, and `dry_run` inputs.

---

## Project Directory Layout

| Path | Purpose |
|---|---|
| `README.md` | Master index & quick-reference cheat sheet (this file) |
| `SUMMARY.md` | Comprehensive technical handover (verified state, architecture, gotchas, pending tasks) |
| `scripts/build-firmware.sh` | Three-layer reproducible OpenWrt builder (disposable worktree + public blueprint + local secrets overlay) |
| `scripts/audit-image.sh` | Automated post-build audit (artifacts, FIT `.itb`, packages, exclusions, `-O2`/hardening flags, permissions, secrets) |
| `scripts/check-openwrt-release.sh` | Upstream stable-only OpenWrt tag detector (`vX.Y.Z`) and GitHub Release deduplication guard |
| `.github/workflows/release-firmware.yml` | Automated daily GitHub Actions workflow to detect, build, audit, and publish stable firmware releases |
| `config/diffconfig-25.12.6` | Audited minimal OpenWrt `.config` seed (`-O2`, hardening, zero `collectd`/`dropbear`/`https-dns-proxy`/Wi-Fi) |
| `config/kernel-nvme-perf.fragment` | Version-agnostic kernel config fragment (built-in NVMe, `-O2`, hardening, zero power-save) |
| `configs/` | Public `files/` rootfs overlay (scrubbed of credentials & private keys) |
| `docs/01`–`07*.md` | Detailed guides covering build, kernel/packages, DNS/Chrony, WireGuard/MQTT, hardware/factory reset, upgrades, and Samba/Aria2/WoL |
| `client-scripts/` | Windows PowerShell & Linux `systemd` SMB3 client mount scripts |
| `uEnv.txt` | U-Boot Native NVMe boot environment |
| `mt7986a-bananapi-bpi-r3-pps-sqw.dtso` | Optional 1 Hz PPS-GPIO Device Tree overlay for DS1307/DS3231 SQW |
| `rebuild-all.sh` | Compatibility wrapper forwarding to `scripts/build-firmware.sh` |
| `setup-nvme-and-flash.sh` | Initial NVMe partitioning/install & eMMC bootloader flash |
| `upgrade-nvme-router.sh` | Backups, live `/boot` `.itb` upgrades, `apk` upgrades, and clean SSH major-version refreshes (prefers `releases/latest/`) |
| `verify-ntp.py` | Upstream NTS / NTP server latency & reachability verifier |

---

## On-Router Management Commands (`/usr/local/bin/`)

| Command on `bpir3` | Purpose |
|---|---|
| `bpi-r3-dns-check.sh` | Verifies AdGuard Home (`:53`), `dnsmasq-full` (`:5354`), DNSSEC `AD`/`SERVFAIL`, ad blocking, cache latency, and `.lan` resolution |
| `bpi-r3-wg.sh` | Manages WireGuard Server (`server-init`, `server-add-peer` + QR code) and Client (`client-import`, `status`) |
| `bpi-r3-wol.sh` | Wake-on-LAN helper (`list`, `add <name> <MAC>`, `wake <name|MAC>`) integrated with LuCI |
| `bpi-r3-hwctl.sh` | Controls PWM fan (`fan full|high|med|low|off`), 26-pin `PWM1`, GPIO lines, LEDs, and prints SoC/NVMe temps |
| `bpi-r3-factory-reset.sh` | Safe native-NVMe factory reset preserving SSH keys, `root` password, Samba/MQTT/AGH auth, and `/srv` data |
| `bpi-r3-bsnl-sqm.sh` | Optional helper to activate BSNL FTTH dual-stack PPPoE + SQM CAKE `diffserv4` |
| `bpi-r3-rtc-sync.sh` | Syncs Chrony-disciplined UTC time to hardware RTC (safely skips if no RTC attached) |
| `bpi-r3-pppoe-redial.sh` | Daily 6:00 AM PPPoE redial (auto-skips if WAN is not `pppoe`) |
| `bpi-r3-safe-reboot.sh` | Outage-aware weekly Monday 6:00 AM reboot (auto-delays during ISP outages to preserve Chrony time) |

---

## Quick Verification After Any Boot or Upgrade

```bash
ssh root@192.168.1.1 '
  uname -a
  cat /etc/openwrt_release | grep DESCRIPTION
  df -h / /boot
  mount | grep -E "mmcblk0|ubi" || echo "ZERO_FLASH_WEAR_OK"
  bpi-r3-dns-check.sh
  bpi-r3-hwctl.sh status
  bpi-r3-wol.sh list
  testparm -s 2>&1 | grep -E "interfaces|vfs objects|valid users"
  chronyc tracking | grep -E "Reference ID|Stratum|RMS offset"
  mosquitto_pub -h bpir3.lan -u <YOUR_MQTT_USER> -P "<YOUR_MQTT_PASSWORD>" -t test/ping -m ok && echo "MQTT_OK"
'
```
