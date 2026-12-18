# Banana Pi BPI-R3 — Wired-Only Native NVMe OpenWrt Stable Firmware

A self-maintaining, lightweight, production-ready custom OpenWrt **Stable** (`mediatek/filogic`, `bananapi_bpi-r3`) firmware distribution for the **Banana Pi BPI-R3** booting **100% natively from an M.2 NVMe SSD** with automated GitHub Actions builds whenever a new official stable OpenWrt release is published.

---

## Core Architecture & Features

* **100% Native NVMe Storage (Zero Onboard Flash Wear):** Cold-boot bootloader (`BL2` + Frank-W NVMe `U-Boot FIP`) resides read-only on eMMC; `/boot` (`nvme0n1p1` FAT32 `BPI-BOOT`) and `/` (`nvme0n1p2` ext4 `BPI-ROOT`) run natively off NVMe with `CONFIG_NVME_CORE=y`, `CONFIG_BLK_DEV_NVME=y`, and `CONFIG_EXT4_FS=y` compiled into the kernel. Onboard eMMC, SPI-NAND, and SPI-NOR are never mounted or written during normal operation.
* **Wired-Only, Hardware-Accelerated Networking:**
  * Native **IPv4 + IPv6 dual-stack** (DHCPv4, DHCPv6, SLAAC, RA, RDNSS, IPv6 Prefix Delegation, permanent RFC 4193 ULA).
  * Complete **PPPoE** support for IPv4 & IPv6 with WAN MSS clamping (`mtu_fix=1`) and Path MTU probing.
  * Full **dual 2.5GbE SFP** support (`sfp1` WAN, `sfp2` LAN via `kmod-sfp`, `kmod-i2c-gpio`, and `ethtool` DOM/EEPROM inspection), including a kernel quirk patch (`patches/kernel/999-net-phy-sfp-hsgq-odi-xpon-ignore-los.patch`) that ignores inverted `RX_LOS` and `TX_FAULT` on `HSGQ-XPON-Stick` and `ODI DFP-34X-2C2` XPON ONU sticks so `sfp1` stays up when live fiber is connected, bundled [`luci-app-onu`](https://github.com/Mr-T-443/luci-app-onu) + `onud` (zero-broker UDP+JSONL telemetry, RTT clock sync, and native LuCI management), and scoped firewall rules for `192.168.0.1` (`Allow-SFP-ONU-NTP` UDP/123 and `Allow-SFP-ONU-UDP` UDP/4177).
  * **VoIP PBX (Asterisk 23 + PJSIP + SRTP):** Pre-bundled minimal Asterisk 23 PJSIP stack (`asterisk-pjsip`, `asterisk-res-rtp-asterisk`, `asterisk-res-srtp`, `asterisk-app-voicemail`, `asterisk-sounds`, `alaw`/`ulaw`/`g722`), hardened `/etc/asterisk/rtp.conf`, dynamic VoIP VLAN hotplug (`/etc/hotplug.d/iface/95-voip-bsnl`), and sanitized BSNL FTTH templates (`pjsip.conf.example`, `extensions.conf.example`; disabled by default with zero secrets in public builds, preserved across NVMe sysupgrades via `/etc/sysupgrade.conf`).
  * **Local IoT MQTT Broker (No LuCI):** `mosquitto-ssl` (TCP `1883` + WebSockets `9001` via `libwebsockets`, `mosquitto_passwd`, `mosquitto_ctrl`, dynamic security, Avahi `_mqtt._tcp` & `_mqtt-ws._tcp` discovery, NVMe persistence under `/etc/mosquitto/data/`, strict `allow_anonymous false`) + `mosquitto-client-ssl`.
  * **VPN, QoS & UPnP:** WireGuard server/client (`kmod-wireguard`, `wireguard-tools`, `luci-proto-wireguard` with LuCI QR codes + `qrencode` CLI), SQM + TC TBF (`sqm-scripts`, `luci-app-sqm`, `kmod-sched-cake`, `kmod-sched-core` with `sch_tbf`, `tc-full`), and nftables UPnP (`miniupnpd-nftables` + `luci-app-upnp`).
  * **Shell, Hardware & Serial Extras:** `bash`, `adb`, USB-serial drivers (`kmod-usb-serial` + `cp210x`/`ftdi`/`ch341`) with `picocom`, `i2c-tools`, `gpiod-tools`, `openssh-sftp-avahi-service`, and `luci-app-commands`.
  * **MediaTek PPE Hardware Flow Offloading** (`kmod-nft-offload`, `flow_offloading_hw=1`), EIP-197 hardware crypto (`kmod-crypto-hw-safexcel`), TCP BBR (`kmod-tcp-bbr`), and `irqbalance`.
  * **Zero Wi-Fi Bloat:** All wireless drivers, radio firmware, WED Wi-Fi offload firmware (`mt7986-wo-firmware`), `wpad`, `hostapd`, `iw`, `wifi-scripts`, and `wireless-regdb` are completely excluded.
* **DNS, DoH & mDNS:**
  * `dnsmasq-full` on port `53` with DNSSEC validation and local `.lan` DHCP hostname resolution.
  * `https-dns-proxy` + `luci-app-https-dns-proxy` providing dual-stack IPv4/IPv6 DNS-over-HTTPS (default Cloudflare + Quad9, configurable in LuCI) while keeping local `.lan` and `.local` resolution intact.
  * `avahi-dbus-daemon` + `avahi-utils` for full RFC 6762/6763 `.local` mDNS & DNS-SD discovery over IPv4 and IPv6.
* **Samba4 NAS & Time Sync:**
  * `samba4-server` + `luci-app-samba4` + `wsdd2` (modern SMB2/SMB3 only, `io_uring`/VFS, authenticated `@nas` share on NVMe `/srv/share`, dual-stack IPv4+IPv6 LAN-only binding, Avahi `_smb._tcp` & Windows WS-Discovery).
  * `chrony-nts` with persistent NVMe drift/NTS storage and dual-stack LAN NTP service.
* **Full OpenSSH & Debug/Admin Tooling:** `openssh-server`, `openssh-client`, `openssh-sftp-server`, `openssh-sftp-avahi-service`, `rsync`, `ttyd` + `luci-app-ttyd`, `bash`, `adb`, `bc`, `gawk`, `jq`, `telnet-bsd`, `bind-dig`, `bind-nslookup`, `tcpdump`, `conntrack`, `socat`, `iftop`, `tmux`, `btop`, `htop`, `ncdu`, `less`, `tree`, `lm-sensors`, `nvme-cli`, `smartmontools`, `fstrim`, `iperf3`, `mtr-nojson`, `curl`, `nano`, `pciutils`, `usbutils`, USB3/UAS + exFAT/VFAT/ext4 storage support.
* **Hardening & Performance:** Built with `-O2 -pipe -mcpu=cortex-a53+crc+crypto`, `STACKPROTECTOR_STRONG`, `FORTIFY_SOURCE=2`, Full `RELRO`, `INIT_STACK_ALL_ZERO`, `HARDENED_USERCOPY`, `PANIC_ON_OOPS` (`5s` auto-reboot), and zero CPU/PCIe/USB/NVMe power-saving throttling.

---

## Automated GitHub Actions Release Pipeline

`.github/workflows/release-firmware.yml` runs daily at `04:00 UTC` (and supports manual `workflow_dispatch` with `tag`, `force_rebuild`, and `dry_run`):

1. **Stable-Only Detection (`scripts/check-openwrt-release.sh`):** Monitors official upstream OpenWrt releases (`downloads.openwrt.org/.versions.json` + upstream git tags strictly matching `vX.Y.Z` — snapshots, release candidates, and prereleases are rejected).
2. **Deduplication:** Skips automatically if a GitHub Release already exists for the latest stable tag.
3. **Clean Reproducible Build (`scripts/build-firmware.sh --ci`):** Compiles sanitized public firmware (`--no-secrets`) directly from the official OpenWrt tag and matching release feed branch, staging [`Mr-T-443/luci-app-onu`](https://github.com/Mr-T-443/luci-app-onu) and enforcing all 154 selected packages and 33 exclusions in `config/packages.json`.
4. **Automated Audit Gate (`scripts/audit-image.sh`):** Validates image size bounds, `SHA256SUMS`, FIT `.itb` structure, `fwtool` device metadata on the NVMe sysupgrade bundle, internal bundle checksums, all 154 selected packages, all 33 exclusions, kernel/compiler flags, `sfp.ko` RX_LOS quirk relocations, POSIX `sh -n` syntax on overlay scripts, and zero leaked secrets. Failed builds are never published.
5. **GitHub Releases Publishing:** Publishes `nvme-sysupgrade.tar`, `openwrt-bpi-r3-nvme.itb`, `rootfs.tar.gz`, `squashfs-sysupgrade.itb`, `sdcard.img.gz`, `uEnv.txt`, `packages.manifest`, `build-provenance.txt`, `diffconfig.actual`, `kernel.config`, `SHA256SUMS`, and upstream changelogs.

---

## Upgrading & Rollback

### 1. LuCI Web Interface (In-Place NVMe Sysupgrade)
1. Download `openwrt-<ver>-mediatek-filogic-bananapi_bpi-r3-nvme-sysupgrade.tar` and `SHA256SUMS` from GitHub Releases and verify `sha256sum -c SHA256SUMS`.
2. In LuCI, navigate to **System → Backup / Flash Firmware → Flash new firmware image**.
3. Upload the `nvme-sysupgrade.tar` bundle with **Keep settings** checked.
4. The built-in `/lib/upgrade/zz-nvme-bpi-r3.sh` handler validates device metadata and internal SHA-256 checksums in RAM, backs up `/boot/openwrt-bpi-r3.itb` to `.itb.bak`, refreshes `/boot` and the OS rootfs on `/dev/nvme0n1p2` while preserving `/srv`, `/home`, `/data`, and all `/etc/sysupgrade.conf` settings (network, PPPoE, Samba, DoH, SSH keys), and reboots cleanly.

### 2. On-Router CLI (Attended-Style GitHub Releases Updater)
Stock OpenWrt Attended Sysupgrade (`owut` / `sysupgrade.openwrt.org`) is intentionally excluded because upstream ImageBuilder uses `CONFIG_NVME_CORE=m`, which cannot boot native NVMe rootfs. Instead, use the built-in GitHub Releases updater:

```sh
bpi-r3-upgrade.sh check                 # Check for a newer stable release
bpi-r3-upgrade.sh list                  # List available releases (for upgrade or rollback)
bpi-r3-upgrade.sh install               # Download latest, verify SHA-256, validate & sysupgrade
bpi-r3-upgrade.sh install v25.12.6      # Install or roll back to a specific release tag
bpi-r3-upgrade.sh rollback-kernel       # Restore /boot/openwrt-bpi-r3.itb.bak
```

### 3. Direct CLI `sysupgrade` & Hardware Rescue
* **Direct CLI:** `sysupgrade /tmp/openwrt-<ver>-mediatek-filogic-bananapi_bpi-r3-nvme-sysupgrade.tar`
* **Hardware SPI-NAND Rescue:** Flip DIP switches to `A=1, B=0, C=1, D=0` and run `./upgrade-nvme-router.sh --upgrade-nvme-ssh root@192.168.1.1 keep` (see `docs/06-UPGRADES-MIGRATION-AND-RECOVERY.md`).

---

## Repository Layout

| Path | Purpose |
|---|---|
| `config/packages.json` | Canonical machine-readable package manifest (99 selected, 40 excluded) |
| `config/diffconfig-25.12.6` | Reproducible OpenWrt `.config` seed aligned with `config/packages.json` |
| `config/kernel-nvme-perf.fragment` | Version-agnostic kernel config fragment (built-in NVMe + ext4, `-O2`, hardening, zero power-save) |
| `patches/kernel/` | Custom kernel patches staged into `target/linux/mediatek/patches-<ver>/` (HSGQ/ODI XPON SFP `RX_LOS` quirk) |
| `configs/` | Public rootfs `files/` overlay (NVMe sysupgrade hook, baseline scripts, DoH, Samba4, Avahi, Chrony, OpenSSH, sysctl) |
| `.github/workflows/release-firmware.yml` | Automated daily stable release detection, build, audit, and GitHub Release publication |
| `scripts/check-openwrt-release.sh` | Stable-only OpenWrt release detector (`vX.Y.Z`) & duplicate-release guard |
| `scripts/build-firmware.sh` | Three-layer reproducible firmware builder + NVMe sysupgrade bundler |
| `scripts/audit-image.sh` | Hard-gate post-build verifier (sizes, checksums, `fwtool` metadata, 99/40 package checks, syntax, secrets) |
| `uEnv.txt` | U-Boot Native NVMe boot environment |
| `setup-nvme-and-flash.sh` | Initial NVMe partitioning/provisioning & eMMC bootloader flashing |
| `upgrade-nvme-router.sh` | Host-side backup, live NVMe sysupgrade, kernel update, and SPI-NAND rescue swap helper |
| `client-scripts/` | Windows PowerShell & Linux `systemd` SMB3 client mount scripts |
| `docs/` | Detailed architecture, networking, storage, upgrade, and recovery documentation |

---

## On-Router Utilities (`/usr/local/bin/`)

| Command | Purpose |
|---|---|
| `bpi-r3-upgrade.sh` | Check, install, or roll back verified GitHub Releases via native NVMe `sysupgrade` |
| `bpi-r3-dns-check.sh` | Verify `dnsmasq-full`, `https-dns-proxy` (DoH), DNSSEC, `.lan` hostnames, and Avahi `.local` mDNS |
| `bpi-r3-factory-reset.sh` | Safe native-NVMe factory reset preserving `ubootenv`, SSH keys, `root` password, Samba auth, and `/srv` |
| `bpi-r3-pppoe-redial.sh` | Optional clean dual-stack PPPoE redial helper (auto-skips if WAN is not PPPoE) |
| `bpi-r3-safe-reboot.sh` | Outage-aware safe reboot preserving Chrony time & `/etc/sysfixtime.stamp` |
