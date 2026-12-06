# Banana Pi BPI-R3 Native NVMe OpenWrt 25.12.6 Stable — Firmware Project

Self-contained, reproducible custom OpenWrt **v25.12.6 Stable** (`Linux 6.12`, `apk`) firmware project for the **Banana Pi BPI-R3** booting **100% natively off an M.2 NVMe SSD** (`500 GB WD Blue SN550`) with:
* **Zero eMMC/NAND runtime wear** (eMMC is read-only at cold boot via Frank-W NVMe U-Boot; `/` and `/boot` run natively on NVMe)
* **Zero power-saving throttling** (CPU performance governor, PCIe ASPM performance, NVMe APST off, USB autosuspend off, Ethernet EEE off, NVMe `none` scheduler)
* **Full OpenSSH (`server`, `client`, `sftp-server`)** — zero Dropbear
* **High-performance Samba4 NAS** (`io_uring` + `sendfile` + `splice`, dual-stack IPv4/IPv6 on `br-lan`, `wsdd2` + Avahi `_smb._tcp`, Windows & Linux client automation scripts)
* **AdGuard Home `1.0.1` + `dnsmasq-full` (`:5354`)** (DoH3/DoH/DoT/DoQ parallel upstreams across Cloudflare, Google & Quad9; 570k+ ad/tracker rules; optimistic caching; per-client logs; Web UI on `:8080`)
* **Chrony NTS Time Server** + optional DS1307/DS3231 RTC + outage-aware Monday reboot
* **IoT-optimized Mosquitto** (dual-stack TCP `1883` + WebSockets `9001` + strict auth + NVMe persistence)
* **WireGuard VPN (Server & Client) + PBR**, **Aria2 + AriaNg**, **Wake-on-LAN (`etherwake` + `luci-app-wol`)**, **`vnstat2`**, **`nlbwmon`**, **`btop`**, and **`ncdu`**

> **Important:** WAN/PPPoE is intentionally left untouched (default DHCP) and no Samba passwords or secrets are committed to this repository.

---

## Project Directory Layout

| Path | Purpose |
|---|---|
| `README.md` | Master index & quick-reference cheat sheet (this file) |
| `SUMMARY.md` | Comprehensive technical handover for engineers & AI coding agents (verified state, architecture, gotchas, pending tasks) |
| `docs/01-BUILD-ENVIRONMENT-AND-COMPILATION.md` | Host prerequisites, worktree setup, scratch & incremental compilation |
| `docs/02-PACKAGES-KERNEL-AND-OPTIMIZATIONS.md` | Lean package list, built-in NVMe kernel patch, zero-power-saving & I/O/network tuning |
| `docs/03-DNS-DOH-AND-CHRONY-NTS.md` | 3-provider DoH (`https-dns-proxy`), `dnsmasq-full` caching/DNSSEC, Chrony NTS & outage-aware reboot |
| `docs/04-WIREGUARD-AND-MQTT-IOT.md` | WireGuard Server/Client + PBR workflows and IoT Mosquitto TCP + WebSockets setup |
| `docs/05-HARDWARE-POWER-AND-FACTORY-RESET.md` | BPI-R3 5V/12V rails, PWM fan/GPIO control (`bpi-r3-hwctl.sh`), DS1307/DS3231 RTC, safe factory reset |
| `docs/06-UPGRADES-MIGRATION-AND-RECOVERY.md` | Minor updates, upgrading to future OpenWrt releases (`25.12.7` / `26.x`), SPI-NAND & UART recovery |
| `docs/07-SAMBA-ARIA2-WOL-AND-UTILITIES.md` | High-performance Samba4 NAS, Aria2 + AriaNg, Wake-on-LAN, vnStat2, nlbwmon & client scripts |
| `client-scripts/windows/Mount-BpiR3-Samba.ps1` | Universal Windows PowerShell auto-discovery, Credential Manager & persistent SMB3 drive mapper |
| `client-scripts/linux/mount-bpir3-samba.sh` | Universal Linux SMB3 client installer, root-only credentials & `systemd` automount configurator |
| `config/diffconfig-25.12.6` | Minimal reproducible OpenWrt `.config` seed (`./scripts/diffconfig.sh`) |
| `config/full-25.12.6.config` | Full resolved `.config` reference |
| `config/kernel-6.12-nvme-perf.patch` | Exact git diff applied to `target/linux/mediatek/filogic/config-6.12` |
| `config/kernel-6.12-nvme-perf.fragment` | Kernel performance + built-in NVMe config lines |
| `configs/` | Custom OpenWrt `files/` rootfs overlay (scrubbed of credentials & private keys) |
| `uEnv.txt` & `openwrt-bpi-r3-nvme.its` | U-Boot NVMe boot environment & clean 6 MiB kernel+FDT FIT image descriptor |
| `mt7986a-bananapi-bpi-r3-pps-sqw.dtso` | Optional 1 Hz PPS-GPIO Device Tree overlay for DS1307/DS3231 SQW |
| `rebuild-all.sh` | One-command repeatable OpenWrt 25.12.6 rebuild (`50 GB ccache`) |
| `setup-nvme-and-flash.sh` | Initial NVMe partitioning/install (USB enclosure OR direct SSH) & eMMC bootloader flash |
| `upgrade-nvme-router.sh` | Backups, live kernel `.itb` upgrades, live `apk` upgrades, and spotless SSH major upgrades |
| `verify-ntp.py` | Upstream NTS / NTP server latency & reachability verifier |

---

## On-Router Management Commands (`/usr/local/bin/`)

| Command on `bpir3` | Purpose |
|---|---|
| `bpi-r3-dns-check.sh` | Verifies all 3 DoH proxies (`5053/5054/5055`), DNSSEC `AD`/`SERVFAIL`, cache latency, and local hostnames |
| `bpi-r3-wg.sh` | Manages WireGuard Server (`server-init`, `server-add-peer` + QR code) and Client (`client-import`, `status`) |
| `bpi-r3-wol.sh` | Wake-on-LAN helper (`list`, `add <name> <MAC>`, `wake <name|MAC>`) integrated with LuCI |
| `bpi-r3-hwctl.sh` | Controls PWM fan (`fan full|high|med|low|off`), 26-pin `PWM1`, GPIO lines, LEDs, and prints SoC/NVMe temps |
| `bpi-r3-factory-reset.sh` | Safe native-NVMe factory reset that restores the full optimized baseline without locking out OpenSSH |
| `bpi-r3-bsnl-sqm.sh` | Optional helper to activate BSNL FTTH dual-stack PPPoE + SQM CAKE `diffserv4` at cutover |
| `bpi-r3-rtc-sync.sh` | Syncs Chrony-disciplined UTC time to hardware RTC (safely skips if no RTC attached) |
| `bpi-r3-pppoe-redial.sh` | Daily 6:00 AM PPPoE redial (automatically skips if WAN is not set to `pppoe`) |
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
