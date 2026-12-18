# Project Handover & Architecture Summary (`SUMMARY.md`)

> **Document Purpose:** Canonical technical reference for the **Banana Pi BPI-R3 Wired-Only Native NVMe OpenWrt Stable** firmware project (`Mr-T-443/bpi-r3-openwrt-nvme`).
>
> **Security Policy:** Zero passwords, password hashes, private keys, SSH public keys, or live `/etc` backups are stored in Git. All public CI builds compile with `--no-secrets`.

---

## 1. Architecture Summary

* **Target:** SinoVoip Banana Pi BPI-R3 (`mediatek/filogic`, `bananapi_bpi-r3`, MT7986A Quad-Core Cortex-A53, 2 GiB DDR4).
* **Baseline:** Official stable OpenWrt `v25.12.6` (`Linux 6.12`, `apk-mbedtls`), auto-tracking future stable `vX.Y.Z` releases via GitHub Actions.
* **Storage Model:** 100% Native NVMe execution (`/boot` FAT32 `BPI-BOOT` on `nvme0n1p1`, `/` ext4 `BPI-ROOT` on `nvme0n1p2`, `fstools_overlay_name=nvme_native_no_overlay`). Built-in kernel `CONFIG_NVME_CORE=y`, `CONFIG_BLK_DEV_NVME=y`, `CONFIG_NVME_HWMON=y`, `CONFIG_EXT4_FS=y`. Zero runtime mounts or writes on eMMC/SPI-NAND/SPI-NOR.
* **Package Manifest (`config/packages.json`):** 86 lean baked-in packages (49 retained hardware/LuCI/core defaults + 35 added packages including `dnsmasq-full`, `openssh-server`, `curl`, `dosfstools`, `tar`, `bash`, `gpiod-tools`, `i2c-tools`, `irqbalance`/`luci-app-irqbalance`, `ttyd`/`luci-app-ttyd`, `luci-app-commands`, and custom-kernel `kmod-*` for WireGuard, CAKE/BBR, DS1307/DS3231 RTC, `pps-gpio`, USB storage/exFAT/UTF-8, USB-ACM, and USB-serial + 2 custom packages `onud` and `luci-app-onu`) and 33 explicit exclusions (`dnsmasq` superseded by `dnsmasq-full`, `dropbear` superseded by `openssh-server`, all Wi-Fi drivers/firmware/management removed, `luci-ssl` and stock ASU/`owut` excluded). The remaining 71 optional userspace packages (Asterisk 23 VoIP, Samba4 NAS, Mosquitto MQTT, `https-dns-proxy` DoH, Avahi mDNS, Chrony NTS, VPN/SQM/UPnP UIs, SFTP/SSH client, disk/net/CLI/hardware debug tools) are deferred to `/usr/local/bin/bpi-r3-install-extras.sh`.
* **SFP ONU & Hardware Extras:** Bundled `onud` + `luci-app-onu` (zero-broker UDP/4177 JSONL telemetry, RTT clock sync, and LuCI management) plus `patches/kernel/999-net-phy-sfp-hsgq-odi-xpon-ignore-los.patch` (`HSGQ-XPON-Stick` + `ODI DFP-34X-2C2`). Optional service configs (`/etc/asterisk/`, `/etc/mosquitto/`, `/etc/samba/`, `/etc/chrony/`, `/etc/avahi/`, `/etc/config/https-dns-proxy`) remain pre-staged for post-boot installation via `bpi-r3-install-extras.sh`.
* **Networking:** Dual-stack IPv4/IPv6 (DHCPv4, DHCPv6, SLAAC, RA, RDNSS, PD, permanent RFC 4193 ULA), PPPoE IPv4/IPv6 + `mtu_fix=1` + Path MTU probing, dual 2.5GbE SFP (`sfp1`/`sfp2`, `kmod-sfp`), MediaTek PPE hardware offloading (`flow_offloading_hw=1`), TCP BBR, `irqbalance`.
* **Factory Reset & Upgrades:** Hardened `bpi-r3-factory-reset.sh` (validates snapshot before wiping `/etc/config/*`), `zz-nvme-bpi-r3.sh` (refreshes `pristine-etc-config.tar.gz` from the new image on every `sysupgrade`), and guarded `bpi-r3-apply-baseline.sh` (keeps `sysntpd` active until `chrony-nts` is installed); see `NOTE.md`.
* **Upgrades & Recovery:** Native NVMe `sysupgrade` hook (`/lib/upgrade/zz-nvme-bpi-r3.sh`) supporting LuCI Web UI and CLI `sysupgrade` with `openwrt-<ver>-mediatek-filogic-bananapi_bpi-r3-nvme-sysupgrade.tar` (carrying OpenWrt `fwtool` metadata + internal `SHA256SUMS`), plus `bpi-r3-upgrade.sh` for GitHub Releases check/install/rollback, `.itb.bak` kernel rollback, `bpi-r3-factory-reset.sh`, and SPI-NAND DIP-switch rescue.

---

## 2. CI / Automated Validation Pipeline

* **Workflow:** `.github/workflows/release-firmware.yml` (daily `04:00 UTC` schedule + `workflow_dispatch` with `tag`, `force_rebuild`, `dry_run`).
* **Release Detection:** `scripts/check-openwrt-release.sh` checks `downloads.openwrt.org/.versions.json` and upstream git tags (`^v[0-9]+\.[0-9]+\.[0-9]+$`), rejecting snapshots/RCs/prereleases and skipping already-published GitHub Releases unless `force_rebuild=true`.
* **Build & Hard Audit Gate:** `scripts/build-firmware.sh --ci` compiles from official upstream sources + `Mr-T-443/luci-app-onu`, packages `nvme-sysupgrade.tar` with `fwtool` metadata, exports `packages.manifest`, and enforces `scripts/audit-image.sh --expect-no-secrets` (image size bounds, `SHA256SUMS`, FIT validation, `fwtool` & internal tar verification, 86 selected / 33 excluded package verification, compiler/kernel flag verification, `sfp.ko` quirk verification, POSIX `sh -n` checks, and zero-secrets verification) before publishing a GitHub Release.
