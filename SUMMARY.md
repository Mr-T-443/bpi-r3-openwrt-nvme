# Project Handover & Architecture Summary (`SUMMARY.md`)

> **Document Purpose:** Canonical technical reference for the **Banana Pi BPI-R3 Wired-Only Native NVMe OpenWrt Stable** firmware project (`Mr-T-443/bpi-r3-openwrt-nvme`).
>
> **Security Policy:** Zero passwords, password hashes, private keys, SSH public keys, or live `/etc` backups are stored in Git. All public CI builds compile with `--no-secrets`.

---

## 1. Architecture Summary

* **Target:** SinoVoip Banana Pi BPI-R3 (`mediatek/filogic`, `bananapi_bpi-r3`, MT7986A Quad-Core Cortex-A53, 2 GiB DDR4).
* **Baseline:** Official stable OpenWrt `v25.12.6` (`Linux 6.12`, `apk-mbedtls`), auto-tracking future stable `vX.Y.Z` releases via GitHub Actions.
* **Storage Model:** 100% Native NVMe execution (`/boot` FAT32 `BPI-BOOT` on `nvme0n1p1`, `/` ext4 `BPI-ROOT` on `nvme0n1p2`, `fstools_overlay_name=nvme_native_no_overlay`). Built-in kernel `CONFIG_NVME_CORE=y`, `CONFIG_BLK_DEV_NVME=y`, `CONFIG_NVME_HWMON=y`, `CONFIG_EXT4_FS=y`. Zero runtime mounts or writes on eMMC/SPI-NAND/SPI-NOR.
* **Package Manifest (`config/packages.json`):** 154 selected packages (49 retained hardware/LuCI/core defaults + 103 added/optional packages including Asterisk 23 PJSIP/SRTP/voicemail/sounds, Mosquitto SSL+WS broker/clients, WireGuard + LuCI + `qrencode`, SQM CAKE + `kmod-sched-core`/`sch_tbf` + `tc-full`/`ip-full`, `miniupnpd-nftables` + `luci-app-upnp`, `bash`, `adb`, CLI debug tools `bc`/`gawk`/`jq`/`telnet-bsd`/`bind-nslookup`/`conntrack`/`socat`/`iftop`/`tmux`/`btop`/`ncdu`/`less`/`tree`, USB-serial/`picocom`, `i2c-tools`, `gpiod-tools`, `openssh-sftp-avahi-service`, and `luci-app-commands` + 2 custom packages `onud` and `luci-app-onu`) and 33 explicit exclusions (`dnsmasq` superseded by `dnsmasq-full`, `dropbear` superseded by `openssh-server`, all Wi-Fi drivers/firmware/management removed, `luci-ssl` and stock ASU/`owut` excluded).
* **SFP ONU, VoIP & Local IoT MQTT:** Bundled `onud` + `luci-app-onu` (zero-broker UDP/4177 JSONL telemetry, RTT clock sync, and LuCI management), minimal Asterisk 23 PJSIP + SRTP stack with dynamic `/etc/hotplug.d/iface/95-voip-bsnl` routing (service disabled by default in public builds; `/etc/asterisk/` preserved across NVMe sysupgrades), and `mosquitto-ssl` + `mosquitto-client-ssl` (TCP `1883` + WebSockets `9001`, Avahi discovery, no LuCI).
* **Networking:** Dual-stack IPv4/IPv6 (DHCPv4, DHCPv6, SLAAC, RA, RDNSS, PD, permanent RFC 4193 ULA), PPPoE IPv4/IPv6 + `mtu_fix=1` + Path MTU probing, dual 2.5GbE SFP (`sfp1`/`sfp2`, `kmod-sfp`, `ethtool`), MediaTek PPE hardware offloading (`flow_offloading_hw=1`), TCP BBR, `irqbalance`.
* **DNS, DoH & mDNS:** `dnsmasq-full` (`:53`, DNSSEC, local `.lan`) + `https-dns-proxy` + `luci-app-https-dns-proxy` (dual-stack Cloudflare `:5053` + Quad9 `:5054`, LAN 53/853 force-DNS) + `avahi-dbus-daemon`/`avahi-utils` (`.local` IPv4+IPv6 mDNS & `_smb._tcp` / `_ntp._udp` DNS-SD).
* **File Sharing & Time:** `samba4-server` + `luci-app-samba4` + `wsdd2` (SMB2/SMB3 only, `io_uring`, authenticated `@nas` `/srv/share`, IPv4+IPv6 LAN-only) + `chrony-nts` (persistent NVMe drift/NTS state).
* **Upgrades & Recovery:** Native NVMe `sysupgrade` hook (`/lib/upgrade/zz-nvme-bpi-r3.sh`) supporting LuCI Web UI and CLI `sysupgrade` with `openwrt-<ver>-mediatek-filogic-bananapi_bpi-r3-nvme-sysupgrade.tar` (carrying OpenWrt `fwtool` metadata + internal `SHA256SUMS`), plus `bpi-r3-upgrade.sh` for GitHub Releases check/install/rollback, `.itb.bak` kernel rollback, `bpi-r3-factory-reset.sh`, and SPI-NAND DIP-switch rescue.

---

## 2. CI / Automated Validation Pipeline

* **Workflow:** `.github/workflows/release-firmware.yml` (daily `04:00 UTC` schedule + `workflow_dispatch` with `tag`, `force_rebuild`, `dry_run`).
* **Release Detection:** `scripts/check-openwrt-release.sh` checks `downloads.openwrt.org/.versions.json` and upstream git tags (`^v[0-9]+\.[0-9]+\.[0-9]+$`), rejecting snapshots/RCs/prereleases and skipping already-published GitHub Releases unless `force_rebuild=true`.
* **Build & Hard Audit Gate:** `scripts/build-firmware.sh --ci` compiles from official upstream sources + `Mr-T-443/luci-app-onu`, packages `nvme-sysupgrade.tar` with `fwtool` metadata, exports `packages.manifest`, and enforces `scripts/audit-image.sh --expect-no-secrets` (image size bounds, `SHA256SUMS`, FIT validation, `fwtool` & internal tar verification, 154 selected / 33 excluded package verification, compiler/kernel flag verification, `sfp.ko` quirk verification, POSIX `sh -n` checks, and zero-secrets verification) before publishing a GitHub Release.
