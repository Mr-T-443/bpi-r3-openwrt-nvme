# Project Handover & Architecture Summary (`SUMMARY.md`)

> **Document Purpose:** Canonical technical handover for engineers and AI coding agents. Reflects the **actual implemented, deployed, and verified state** as of **2026-12-07 (IST)**, explicitly separating completed/verified items from synced-pending-rebuild, unverified, and pending user tasks. Keep this file updated whenever packages, configs, patches, or deployment state change.
>
> **Security Policy:** Zero passwords, password hashes, private keys, SSH public keys, device serial numbers, or live `/etc` backups are stored in this repository. Placeholders and `.example` templates mark where local secrets belong.

---

## 1. Project Overview & Objectives

This project is a self-contained, reproducible custom **OpenWrt `v25.12.6` Stable** (`Linux 6.12.112`, `apk`) firmware build, deployment, and operations framework for the **SinoVoip Banana Pi BPI-R3** (`mediatek/filogic`).

### Core Engineering Goals
1. **100% Native NVMe Execution (Zero eMMC/NAND Runtime Wear):** Boot directly from an M.2 NVMe SSD (`/boot` FAT32 on `nvme0n1p1`, `/` native ext4 on `nvme0n1p2`). Onboard eMMC stores only the cold-boot bootloader (`BL2` + NVMe-enabled Frank-W `U-Boot FIP`) and is never mounted or written during runtime.
2. **Official Stable Release Only:** Built strictly from the pinned `v25.12.6` release tag and release-pinned feeds — no `SNAPSHOT` instability or kernel ABI churn, enabling reliable live `apk` package updates.
3. **Zero Power-Saving / Zero Throttling:** Disable CPU frequency down-scaling, PCIe ASPM sleep, NVMe APST sleep, USB autosuspend, and Ethernet EEE across kernel config, kernel boot arguments, and runtime boot scripts for deterministic low latency (FPS gaming, VoIP, MQTT, DNS, NAS).
4. **Full OpenSSH (Zero Dropbear):** Replace Dropbear completely with `openssh-server`, `openssh-client`, `openssh-sftp-server`, `openssh-keygen`, `rsync`, and `sshfs`.
5. **High-Reliability Local Infrastructure:**
   * **DNS/Filtering:** `adguardhome` `1.0.1` on port `53` (parallel Cloudflare DoH3/DoT + Google DoH/DoT + Quad9 DoQ/DoH, 570k+ curated ad/tracker rules, `16 MiB` optimistic cache, DNSSEC `AD`, per-client query log, Web UI `:8080`, persistent `/srv/data/adguardhome`) paired with `dnsmasq-full` on port `5354` (DHCPv4 Option 6/42, IPv6 RDNSS/RA/DHCPv6, local `.lan` & PTR). `https-dns-proxy` removed.
   * **Time:** `chrony-nts` (36 verified NTS + 15 India/Asia fallback servers, dual-stack LAN NTP, outage holdover, optional DS1307/DS3231 RTC, outage-aware Monday reboot).
   * **IoT Broker:** `mosquitto-ssl` (TCP `1883` + WebSockets `9001`, strict authentication, NVMe persistence).
   * **NAS & Downloads:** High-performance `samba4-server` (`io_uring` + `sendfile` + `splice`, dual-stack IPv4/IPv6, `wsdd2` + Avahi `_smb._tcp`) + `aria2c` + `ariang` Web UI + Windows/Linux client automation scripts.
   * **VPN, QoS & Admin:** WireGuard Server & Client + Policy-Based Routing (`pbr`), SQM CAKE `diffserv4` + dual-stack `nftables` DSCP QoS, Wake-on-LAN (`etherwake` + `luci-app-wol`), persistent `vnstat2` & `nlbwmon`.
6. **Lean, Reproducible & Factory-Reset Safe:** Strip onboard Wi-Fi stack (router used as wired/SFP core router), Dropbear, Perl, target Python3, `mwan3`, `hd-idle`, and unused filesystems. Provide a safe native-NVMe factory reset (`bpi-r3-factory-reset.sh`) that never locks out SSH or breaks LuCI.
7. **PPPoE Untouched:** Leave `network.wan` on default DHCP so BSNL FTTH PPPoE is configured manually by the user at cutover.

---

## 2. Target Hardware & Host Build Environment

### Target Router Hardware (`bpir3`)
| Component | Specification / Live Verified Detail |
|---|---|
| **Board** | SinoVoip Banana Pi BPI-R3 (`bananapi_bpi-r3`) |
| **SoC / CPU** | MediaTek MT7986A (Filogic 830), Quad-Core ARM Cortex-A53 (`aarch64_cortex-a53`) |
| **RAM** | 2 GiB DDR4 (`2036 MiB` usable; ~`288 MiB` used / `1,692 MiB` available with AdGuard Home + 570k rules + all services active) |
| **Primary Storage** | M.2 Key-M PCIe Gen3 x2 NVMe SSD — `WDC WDS500G2B0C-00PXH0` (WD Blue SN550 500 GB, FW `211210WD`) |
| **NVMe Partitions** | `nvme0n1p1`: `511 MiB` FAT32 (`BPI-BOOT`, mounted at `/boot`, `12.1 MiB` used)<br>`nvme0n1p2`: `456.9 GiB` ext4 (`BPI-ROOT`, mounted at `/`, `197.1 MiB` used) |
| **Onboard eMMC (8 GB)** | Read-only at cold boot: `mmcblk0boot0` (`bpi-r3_emmc_bl2.img`) + `mmcblk0p3` (`bpi-r3_emmc_fip.bin`). **0 runtime mounts.** |
| **Onboard SPI-NAND (128 MB)** | Retains stock OpenWrt as instant hardware rescue (`DIP: A=1, B=0, C=1, D=0`) |
| **Networking** | 2x 2.5GbE SFP (`sfp1`, `sfp2`) + 5x 1GbE RJ45 (`wan`, `lan1`–`lan4` via MT7531 switch). Onboard Wi-Fi intentionally stripped. |
| **Hardware Expansion** | 26-pin 3.3V GPIO header (`gpiochip0`, 101 lines), `i2c-0` (`i2c-mt65xx` header), `i2c-1/2` (SFP cages), `spi1`, `pwmchip0` (PWM0 fan + PWM1 Pin 7), `ttyS0–S2`, `CN23`/`CN22` PWM fan, `CN34`/`VH3.96` fixed 5V/12V rails |

### Build Host (`minipc`)
| Property | Actual Detail |
|---|---|
| **OS / Kernel** | Ubuntu 26.10 (`Linux 7.3.0-11-generic x86_64`) |
| **Resources** | 4 CPU threads (`make -j5`, `make download -j8`), 15 GiB RAM, 348 GiB free NVMe |
| **Main OpenWrt Repo** | `/home/shuhaib/openwrt` (upstream mirror + shared `dl/` + `50 GB` `.ccache`, ~4.4 GB populated) |
| **Stable Build Worktree** | `/home/shuhaib/openwrt-build-v25.12.6` — disposable worktree at `64900e756e` (`v25.12.6`), symlinks `dl` & `.ccache` to `/home/shuhaib/openwrt/` |
| **Build & Audit Pipeline** | Three-layer `scripts/build-firmware.sh` + `scripts/audit-image.sh` + `/home/shuhaib/.bpi-r3-secrets/` (read-only local secrets) |
| **Custom Bootloader Trees** | `/home/shuhaib/u-boot` (Frank-W `2026-07-bpi`, commit `191a500a59c`) & `/home/shuhaib/mtk-atf` (commit `5ef7f379d5d`) |
| **Project / Git Repo Root** | `/home/shuhaib/bpi-r3-nvme-out/` (GitHub: `Mr-T-443/bpi-r3-openwrt-nvme`) |
| **Verified Live Backup** | `/home/shuhaib/bpi-r3-backups/latest` (untouched live router `/etc` + config backup) |

### Pinned OpenWrt `v25.12.6` Feeds (`openwrt-25.12` branch, `build-provenance.txt`)
* `packages`: `c0b9fa485736fcf9786ddf41a27ff484708024ce` (includes `adguardhome 1.0.1-r1` + `golang1.27`)
* `luci`: `397a3fe3ec07ed6a9c7860fbd3acaffd7682ef33`
* `routing`: `bfe1c696846e6c5bf69df97d155f639879cf9729`
* `telephony`: `c58ec5a6703966dcccb53d0919698c8aba3a9ef5`
* `video`: `094bf58da6682f895255a35a84349a79dab4bf95`

---

## 3. Implementation & Verification Status Matrix

| Area | Live on `bpir3` | In Git (`configs/` + `config/`) | Baked in Local `rootfs.tar.gz` | Verification Status |
|---|:---:|:---:|:---:|---|
| **eMMC NVMe Bootloader (`bl2` + `fip`)** | Yes | Docs + Scripts | N/A | **Verified** — boots NVMe natively, 0 eMMC/NAND mounts |
| **OpenWrt `25.12.6` (`Linux 6.12.112`)** | Yes | Yes | Yes | **Verified** — `r33311-981c978eff`, `456.9G` `/` + `/boot` |
| **Kernel Patch (Built-In NVMe + Zero Power-Save)** | Yes | Yes | Yes | **Verified** — `pcie_aspm=[performance]`, `usbcore.autosuspend=-1`, NVMe queue `[none]`, EEE off |
| **Full OpenSSH `10.6_p2` + SFTP (No Dropbear)** | Yes | Yes | Yes | **Verified** — Ed25519 SSH + `sftp` live tested; Dropbear absent |
| **AdGuard Home `1.0.1` (Port 53, DoH3/DoT/DoQ) + `dnsmasq-full:5354`** | Yes | Yes | Yes | **Verified** — 570,111 rules active, `doubleclick.net`→`0.0.0.0`/`::` (`0.24 ms`), DNSSEC `ad`+`SERVFAIL`, dual-stack IPv4+IPv6, DHCP Opt 6+RDNSS, `fw4` port 53 intercept & 853 block, Web UI `:8080` auth enabled, `https-dns-proxy` purged |
| **Chrony NTS + Outage-Aware Monday Reboot** | Yes | Yes | Yes | **Verified** — Stratum 4 (`time.cloudflare.com`, RMS `6.75 ms`); `bpi-r3-safe-reboot.sh --check` passed |
| **MQTT (`mosquitto-ssl`, TCP 1883 + WS 9001 + Auth)** | Yes | Config + `.example` | Yes | **Verified** — anon blocked, bidirectional QoS 1 TCP↔WS passed, NVMe persistence survived restart, WAN blocked |
| **Safe Native-NVMe Factory Reset** | Yes | Yes | Yes | **Verified** — full wipe/reset executed live; `uhttpd` `-u /ubus` fix + `chmod 750 /root` + AGH/Samba4 golden snapshot updated live & synced to repo |
| **Samba4 High-Performance NAS (`io_uring`, IPv4+IPv6)** | Yes | Yes | Yes | **Verified** — `testparm -s` clean, TCP `445` reachable on IPv4 & IPv6 ULA, Avahi `_smb._tcp` + `wsdd2` active, WAN blocked, `root` enabled in `nas` group & authenticated |
| **Aria2 + AriaNg Web UI (`/srv/downloads`)** | Yes | Yes | Yes | **Verified** — `aria2c` `1.37.0` RPC `6800` + `http://bpir3.lan/ariang/` HTTP 200 OK, WAN blocked |
| **Wake-on-LAN (`etherwake`, `luci-app-wol`, `bpi-r3-wol.sh`)** | Yes | Yes | Yes | **Verified** — installed & `bpi-r3-wol.sh list` detects LAN hosts; magic packet wake test pending target PC |
| **NVMe Monitoring (`vnstat2`, `nlbwmon`, `btop`, `ncdu`)** | Yes | Yes | Yes | **Verified** — `vnstatd` & `nlbwmon` writing to `/srv/data/{vnstat,nlbwmon}` |
| **Windows & Linux Samba Client Scripts** | N/A (client) | Yes | N/A | **Partially verified** — `bash -n` passed; live mount R/W test **pending user creating Samba credentials** |
| **WireGuard Server / Client + PBR** | Installed | Yes | Yes | **Installed, unconfigured** — packages & `bpi-r3-wg.sh` ready; no tunnels/peers created yet |
| **BSNL FTTH PPPoE + SQM CAKE `diffserv4`** | Ready | Yes | Yes | **Intentionally untouched** — `wan` stays `dhcp`; `table inet dscp_qos` loaded; awaiting user cutover |
| **DS1307 / DS3231 Hardware RTC + 1 Hz PPS** | Driver/init ready | Yes | Yes | **Unverified on hardware** — no RTC physically attached yet (scripts safely skip); DS3231 upgrade documented |

> **Clean Reproducible Build Deployed & Verified Live (`releases/latest/`):** On 2026-12-07 05:18 IST, `scripts/build-firmware.sh --tag v25.12.6 --clean-worktree` completed a full scratch build (`-O2 -pipe -mcpu=cortex-a53+crc+crypto`, hardening flags, `openwrt-25.12` feeds, `~/.bpi-r3-secrets/`) producing `367` baked `apk` packages and passing `scripts/audit-image.sh --expect-secrets` with `0` failures. On 2026-12-07 10:12 IST, the image was clean-installed onto `bpir3` NVMe via SPI-NAND rescue (`GNU tar --numeric-owner -xzpf`) and verified live at 10:25 IST: `0` pending `/etc/uci-defaults`, factory-reset snapshots created, `ZERO_FLASH_WEAR_OK`, `367` packages, `570,111` AdGuard Home rules (`0 ms` cache hits), pre-authenticated SSH/LuCI/AGH/Samba4/Mosquitto, Chrony NTS Stratum 1 lock, and **`~288 MiB` used / `~1,692 MiB` available** out of `2,036 MiB` RAM.

---

## 4. Architecture & Custom Modifications

### 4.1 Boot Chain & Storage Architecture
1. **MT7986 BootROM** reads DIP switches (`A=0, B=1, C=1, D=0` → eMMC).
2. **eMMC `mmcblk0boot0`** loads custom **MTK ATF BL2** (`bpi-r3_emmc_bl2.img`).
3. **eMMC `mmcblk0p3`** loads **BL31 + Frank-W U-Boot `2026-07-bpi`** (`bpi-r3_emmc_fip.bin`) with PCIe Gen3 + NVMe drivers and `bootmenu_default=3`.
4. **U-Boot** runs `pci enum; nvme scan`, loads `/uEnv.txt` and `/openwrt-bpi-r3.itb` (a lean `6.2 MiB` kernel+FDT+overlays FIT built from `openwrt-bpi-r3-nvme.its` without an unused SquashFS loadable) from `nvme 0:1` (FAT32 `BPI-BOOT`).
5. **Linux `6.12.112`** initializes PCIe Gen3 and NVMe using **built-in** drivers (`CONFIG_NVME_CORE=y`, `CONFIG_BLK_DEV_NVME=y`, `CONFIG_EXT4_FS=y`) and mounts `/dev/nvme0n1p2` directly read-write as `/` (`fstools_overlay_name=nvme_native_no_overlay` prevents `mount_root` from ever attaching SPI-NAND's `rootfs_data`).

### 4.2 Compiler Flags & Kernel Fragment (`config/kernel-nvme-perf.fragment`)
* **Userspace & Kernel Compiler Flags (`config/diffconfig-25.12.6`):**
  * `CONFIG_TARGET_OPTIMIZATION="-O2 -pipe -mcpu=cortex-a53+crc+crypto"`
  * `CONFIG_OPENSSL_OPTIMIZE_SPEED=y`, `CONFIG_ZLIB_OPTIMIZE_SPEED=y`
  * `CONFIG_KERNEL_CC_OPTIMIZE_FOR_PERFORMANCE=y`
  * `CONFIG_PKG_CC_STACKPROTECTOR_STRONG=y`, `CONFIG_KERNEL_CC_STACKPROTECTOR_STRONG=y`
  * `CONFIG_PKG_FORTIFY_SOURCE_2=y`, `CONFIG_PKG_RELRO_FULL=y`
* **Kernel Fragment (`config/kernel-nvme-perf.fragment`, merged into `target/linux/mediatek/filogic/config-6.12`):**
  * `CONFIG_CC_OPTIMIZE_FOR_PERFORMANCE=y`, `CONFIG_INIT_STACK_ALL_ZERO=y`, `CONFIG_HARDENED_USERCOPY=y`, `CONFIG_PANIC_ON_OOPS=y`, `CONFIG_PANIC_TIMEOUT=5`
  * `CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y` (disabled `USERSPACE`, `POWERSAVE`, `CONSERVATIVE`, `ONDEMAND`, `SCHEDUTIL`)
  * `CONFIG_PCIEASPM_PERFORMANCE=y` (disabled `POWERSAVE` / `POWER_SUPERSAVE`)
  * `CONFIG_USB_AUTOSUSPEND_DELAY=-1`
  * `CONFIG_NVME_CORE=y`, `CONFIG_BLK_DEV_NVME=y`, `CONFIG_NVME_HWMON=y`, `# CONFIG_NVME_MULTIPATH is not set`
  * `CONFIG_CPU_IDLE`, `CONFIG_SUSPEND`, `CONFIG_HIBERNATION` all remain unset (`generic/config-6.12`).

### 4.3 Boot Arguments (`uEnv.txt`)
```text
fit=openwrt-bpi-r3.itb
root=/dev/nvme0n1p2 rootfstype=ext4 rootwait rw
bootopts=console=ttyS0,115200n1 pci=pcie_bus_perf pcie_aspm=performance nvme_core.default_ps_max_latency_us=0 usbcore.autosuspend=-1 fstools_overlay_name=nvme_native_no_overlay
setbootconf=run checkmmc checkspi; if test "$spidev" = "nand"; then env set bootconf "#config-mt7986a-bananapi-bpi-r3#mt7986a-bananapi-bpi-r3-emmc#mt7986a-bananapi-bpi-r3-nand"; else env set bootconf "#config-mt7986a-bananapi-bpi-r3#mt7986a-bananapi-bpi-r3-emmc#mt7986a-bananapi-bpi-r3-nor"; fi
```

### 4.4 Runtime Performance & Sysctl Tuning
* **`/etc/init.d/bpi-r3-perf` (`START=12`):** Forces CPU `performance` governor, `/sys/module/pcie_aspm/parameters/policy=performance`, `power/control=on` on all PCIe/NVMe/USB/net devices, NVMe block queue (`scheduler=none`, `add_random=0`, `rq_affinity=2`, `read_ahead_kb=256`, `nr_requests=256`), disables Ethernet **EEE** (`ethtool --set-eee ... eee off`) on `eth0`, `wan`, `lan1`–`lan4`, `sfp1`, `sfp2`, and sets `usbcore.autosuspend=-1`.
* **`/etc/sysctl.d/99-bpi-r3-opt.conf`:** `default_qdisc=fq_codel`, `tcp_congestion_control=bbr`, `tcp_mtu_probing=1`, `tcp_fastopen=3`, `tcp_ecn=1`, `tcp_tw_reuse=1`, `tcp_slow_start_after_idle=0`, `16 MiB` socket buffers, `netdev_max_backlog=4096`, `netdev_budget=600`, `somaxconn=2048`, `rp_filter=2`, `net.ipv6.ip_nonlocal_bind=1`, `nf_conntrack_max=65536`, `nf_conntrack_acct=1`, `vm.swappiness=1`, `vm.vfs_cache_pressure=50`, `vm.dirty_background_ratio=5`, `vm.dirty_ratio=15`.

---

## 5. Package Selection Summary (`config/diffconfig-25.12.6`)

### Explicitly Stripped Bloat
`dropbear`, `collectd`, `luci-app-statistics`, `rrdtool1`, `librrd1`, `https-dns-proxy`, `luci-app-https-dns-proxy`, `dnsmasq` (replaced by `dnsmasq-full`), `wpad-basic-mbedtls`, `hostapd-common`, `iw`, `kmod-cfg80211`, `kmod-mac80211`, `kmod-mt7915e`, `kmod-mt7986-firmware`, `wifi-scripts`, `wireless-regdb`, `hd-idle`, `mwan3`, `lm-sensors-detect` (removes Perl), `bluez`, target `python3`, `btrfs`/`f2fs`/`ntfs-3g`/`ata-ahci`.

### Included Functional Suites (`367` total baked `apk` packages in `releases/latest/`)
* **SSH & File Transfer:** `openssh-server`, `openssh-client`, `openssh-sftp-server`, `openssh-keygen`, `openssh-sftp-avahi-service`, `rsync`, `sshfs`, `kmod-fuse`.
* **DNS & Time:** `adguardhome` (`1.0.1-r1`, built with `golang1.27`), `dnsmasq-full` (`dnssec`, `nftset`, `dhcpv6`, `conntrack`), `chrony-nts`, `ca-bundle`, `ca-certificates`, `avahi-dbus-daemon`, `avahi-utils`, `kmod-rtc-ds1307`, `kmod-pps`, `kmod-pps-gpio`, `pps-tools`.
* **IoT MQTT:** `mosquitto-ssl` (`MOSQUITTO_LWS`, `MOSQUITTO_PASSWD`, `MOSQUITTO_CTRL`, `MOSQUITTO_DYNAMIC_SECURITY`, `libwebsockets-full`), `mosquitto-client-ssl`.
* **NAS & Downloads:** `samba4-server`, `luci-app-samba4`, `wsdd2`, `aria2`, `aria2-openssl`, `luci-app-aria2`, `ariang`.
* **VPN, QoS, Routing & DDNS:** `wireguard-tools`, `kmod-wireguard`, `luci-proto-wireguard`, `qrencode`, `luci-lib-uqr`, `pbr`, `luci-app-pbr`, `sqm-scripts`, `luci-app-sqm`, `kmod-sched-cake`, `kmod-ifb`, `kmod-tcp-bbr`, `irqbalance`, `luci-app-irqbalance`, `kmod-crypto-hw-safexcel`, `cloudflared`, `ddns-scripts`, `ddns-scripts-cloudflare`, `luci-app-ddns`, `luci-proto-ipv6`, `luci-proto-ppp`.
* **Wake-on-LAN & Monitoring:** `etherwake`, `luci-app-wol`, `vnstat2`, `vnstati2`, `luci-app-vnstat2`, `nlbwmon`, `luci-app-nlbwmon`, `btop`, `htop`, `ncdu`, `iftop`, `mtr-nojson`, `iperf3`, `tcpdump`, `bind-dig`, `ethtool`, `conntrack`, `ip-full`.
* **NVMe, Filesystems & BPI-R3 Hardware:** `kmod-nvme`, `nvme-cli`, `smartmontools`, `fstrim`, `fio`, `block-mount`, `e2fsprogs`, `dosfstools`, `parted`, `gdisk`, `lsblk`, `blkid`, `wipefs`, `kmod-fs-{ext4,vfat,exfat}`, `gpiod-tools`, `i2c-tools`, `kmod-i2c-gpio`, `kmod-spi-dev`, `kmod-w1*`, `kmod-hwmon-pwmfan`, `lm-sensors`, `sysfsutils`, `picocom`, `ser2net` (disabled at boot), `kmod-usb3`, `kmod-usb-{acm,serial,serial-ch341,serial-cp210x,serial-ftdi,storage-uas}`, `pciutils`, `usbutils`.
* **Admin & Web UI:** `luci`, `luci-app-firewall`, `luci-app-package-manager`, `luci-app-commands`, `luci-app-ttyd`, `ttyd`, `tmux`, `nano`, `bash`, `jq`, `tree`, `curl`, `socat`, `less`, `grep`, `sed`, `diffutils`.

---

## 6. Service Configurations & Key Design Decisions

### 6.1 Networking & Firewall
* **LAN (`br-lan`):** `192.168.1.1/24` + permanent RFC 4193 IPv6 ULA (`fd85:1a88:fe8e::/48`, `ip6assign=60`) + DHCPv4 Option 42 (`42,0.0.0.0`) + SLAAC + DHCPv6 server (`ra_default=1`). `packet_steering=1`.
* **WAN (`br-wan`):** Left untouched (`wan=dhcp`, `wan6=dhcpv6`) for manual user PPPoE cutover.
* **Firewall (`firewall4`):** `flow_offloading=0` and `flow_offloading_hw=0` (required for accurate SQM CAKE shaping). `input_wan` drops all external access to SMB (`445`), Aria2 RPC (`6800`), MQTT (`1883`/`9001`), SSH (`22`), and LuCI (`80`).
* **DSCP QoS (`/usr/share/nftables.d/ruleset-post/90-dscp-qos.nft`):** Loaded into `table inet dscp_qos` (`postrouting` mangle hook on `pppoe-wan`), classifying Bulk (>50 MB) → `CS1`, FPS Gaming/Interactive → `CS4`, Voice/VoIP/WhatsApp/DNS/NTP/ICMP → `EF`.

### 6.2 DNS, AdGuard Home `1.0.1` & Encrypted DoH3/DoT/DoQ (`docs/03`)
* **AdGuard Home (`:53` DNS, `:8080` Web UI, `/srv/data/adguardhome` NVMe `work_dir`):**
  * Parallel encrypted outbound upstreams: Cloudflare (`h3://cloudflare-dns.com/dns-query`, `tls://one.one.one.one`), Google (`https://dns.google/dns-query`, `tls://dns.google`), Quad9 (`quic://dns.quad9.net`, `https://dns.quad9.net/dns-query`), fallback AdGuard Unfiltered (`https://`, `tls://`).
  * Local/PTR routing: `[/lan/]127.0.0.1:5354`, `[//]127.0.0.1:5354`, `local_ptr_upstreams: ["127.0.0.1:5354"]`.
  * Caching & filtering: `16 MiB` RAM cache + `cache_optimistic: true` (`60s–86400s`), `enable_dnssec: true`, `AdGuard DNS filter` + `HaGeZi Multi PRO` + `HaGeZi TIF Mini` (`570,111` active rules) + Firefox/iCloud canary rules.
  * Web UI authentication enabled locally on `bpir3` (Git config keeps `users: []`).
* **`dnsmasq-full` (`:5354`, avoiding Avahi mDNS `:5353`):** `noresolv=1`, zero upstream servers (loop-free), explicit DHCP Option `6,192.168.1.1`, Option `42,0.0.0.0`, and IPv6 RDNSS `fd85:1a88:fe8e::1`.
* **Firewall & QoS Enforcement:** `fw4` DNAT-redirects rogue LAN IPv4/IPv6 port `53` → `:53`, rejects outbound LAN→WAN port `853` (TCP/UDP), blocks WAN `:53`/`:8080`; `90-dscp-qos.nft` marks outbound `tcp/udp 53, 853` as **EF**.
* **Pre-AdGuard-Home Rollback Snapshot (local on `minipc`, gitignored):** `/home/shuhaib/bpi-r3-nvme-out/router-backups/latest-pre-adguardhome/` (`restore-pre-adguardhome.sh`).

### 6.3 Chrony NTS, Optional Hardware RTC & Scheduled Maintenance (`docs/03`, `docs/05`)
* **`/etc/chrony/chrony.conf`:** 36 verified NTS + 15 India/Asia fallback servers (zero leap-smearing), NVMe `driftfile` & `ntsdumpdir`, `local stratum 8` outage holdover, `clientloglimit 100000`, `rtcsync`.
* **`/etc/init.d/ds1307-rtc` (`START=11`):** Auto-detects `i2c-mt65xx` bus, safely no-ops if no RTC is attached. Upgrading to a 3.3V **DS3231** later requires zero rebuilds (2-line `sed` documented in `docs/05`).
* **Crontab (`/etc/crontabs/root`, IST):**
  * `30 5 * * 0` — `/sbin/fstrim -v /` (weekly NVMe TRIM)
  * `0 6 * * 0,2,3,4,5,6` — `/usr/local/bin/bpi-r3-pppoe-redial.sh` (auto-skips if `wan.proto != pppoe`)
  * `0 6 * * 1` — `/usr/local/bin/bpi-r3-safe-reboot.sh` (outage-aware: if internet is down, delays up to 12h rechecking every 5 min, waits 60s after link returns + Chrony sync, touches `/etc/sysfixtime.stamp`, then reboots)
  * `0 */6 * * *` — `/usr/local/bin/bpi-r3-rtc-sync.sh` (skips cleanly if `/dev/rtc0` absent)

### 6.4 OpenSSH, MQTT, Samba4, Aria2, WireGuard & WoL (`docs/04`, `docs/07`)
* **OpenSSH (`/etc/ssh/sshd_config`):** Port `22`, `Subsystem sftp /usr/lib/sftp-server`, `UseDNS no`, `PermitEmptyPasswords no`. `/root` is `chmod 750` (required for `StrictModes`), `/root/.ssh` `700`, `authorized_keys` `600`.
* **Mosquitto (`/etc/mosquitto/mosquitto.conf`):** Listeners `1883` (TCP) & `9001` (WebSockets), `per_listener_settings false`, `allow_anonymous false`, `set_tcp_nodelay true`, `nofile=4096`, `memory_limit 64 MiB`, NVMe persistence in `/etc/mosquitto/data/mosquitto.db` (`autosave_interval 300`).
* **Samba4 (`/etc/samba/smb.conf.template`, `/etc/config/samba4`, `/etc/hotplug.d/iface/95-samba4-ipv6`):**
  * Shares: `\\bpir3.lan\share` (`/srv/share`) and `\\bpir3.lan\downloads` (`/srv/downloads`), both `valid users = @nas`, `force group = +nas` (`GID 1000`), `create_mask 0664`, `dir_mask 0775`, `guest_ok no`, `read_only no`.
  * Performance & safety: SMB2_02–SMB3 only (`disable_netbios=1`, TCP `445` only), `vfs objects = io_uring`, `aio read/write size = 1`, `min receivefile size = 16384`, `use sendfile = yes`, `server multi channel support = yes`, `samba_nice = -5`, `fake oplocks = no`, `strict locking = auto`.
  * IPv6 binding fixed via `net.ipv6.ip_nonlocal_bind = 1` + hotplug reload on `lan`/`wan6`.
  * **Client Scripts:** `client-scripts/windows/Mount-BpiR3-Samba.ps1` and `client-scripts/linux/mount-bpir3-samba.sh`.
* **Aria2 + AriaNg (`/etc/config/aria2`):** Runs as `aria2` (member of `nas`), downloads to `/srv/downloads`, persistent session/DHT6 in `/srv/data/aria2`, `file_allocation=falloc`, `disk_cache=64M`, `epoll`, `umask=0002`, JSON-RPC port `6800`, AriaNg static UI at `http://bpir3.lan/ariang/`.
* **WireGuard & PBR (`/usr/local/bin/bpi-r3-wg.sh`):** Dual-stack Server (`server-init`, `server-add-peer` with terminal QR code) and Client (`client-import` with `MTU 1380` & `persistent_keepalive=25`). `pbr` stays disabled until user enables policy rules.
* **Wake-on-LAN (`/etc/config/etherwake`, `/usr/local/bin/bpi-r3-wol.sh`):** Bound to `br-lan` with broadcast enabled; managed via CLI or **LuCI → Services → Wake on LAN**.
* **Hardware Power Controls (`/usr/local/bin/bpi-r3-hwctl.sh`):** `CN34` (5V/12V) and `VH3.96` (12V) are hardwired always-on in BPI-R3 hardware (require external 3.3V MOSFET/relay on a `gpiochip0` pin for software switching). `CN23`/`CN22` PWM fan (inverted `0`=full, `255`=off), 26-pin `PWM1`, all 101 `gpiochip0` lines, and LEDs are software-controlled via `bpi-r3-hwctl.sh`.

---

## 7. Build, Deployment, Upgrade & Recovery Workflows

### Build & Rebuild (on `minipc`)
* **Three-layer reproducible clean build (`50 GB ccache`):**
  * `./scripts/build-firmware.sh --tag v25.12.6 --clean-worktree` (builds in disposable `/home/shuhaib/openwrt-build-v25.12.6`, merges `configs/` + `/home/shuhaib/.bpi-r3-secrets/`, outputs to `releases/<tag>-<timestamp>/` → `releases/latest`, and runs `scripts/audit-image.sh --expect-secrets`).
  * `./rebuild-all.sh` forwards to `scripts/build-firmware.sh`.
* **Incremental overlay-only rebuild (~1 min):** `cd /home/shuhaib/openwrt-build-v25.12.6 && make package/install target/install -j5`.
* **Save `.config` / `files/` edits back to Git:**
  ```bash
  cd /home/shuhaib/openwrt-build-v25.12.6
  ./scripts/diffconfig.sh > /home/shuhaib/bpi-r3-nvme-out/config/diffconfig-25.12.6
  cp -f .config /home/shuhaib/bpi-r3-nvme-out/config/full-25.12.6.config
  ```

### Updates & Upgrades (from `minipc`)
* **Pull `/etc` backup:** `./upgrade-nvme-router.sh --backup root@bpir3.lan` (uses `/etc/sysupgrade.conf` which preserves `/etc/config`, `/etc/passwd`, `/etc/group`, `/etc/shadow`, `/etc/ssh`, `/root/.ssh`, `/etc/samba/*`, `/etc/mosquitto/*`, `/etc/chrony/*`, `/etc/wireguard`, `/etc/vnstat.conf`, `/usr/share/bpi-r3`).
* **Live package updates:** `./upgrade-nvme-router.sh --packages root@bpir3.lan`.
* **Live atomic kernel `.itb` + `uEnv.txt` update (with `.bak` rollback):** `./upgrade-nvme-router.sh --kernel root@bpir3.lan`.
* **Spotless major-release upgrade (e.g., `25.12.7` / `26.x`) via SPI-NAND rescue (no USB enclosure):**
  1. `./upgrade-nvme-router.sh --backup root@bpir3.lan`
  2. Flip DIP switches to SPI-NAND (`A=1, B=0, C=1, D=0`) & boot.
  3. `./upgrade-nvme-router.sh --upgrade-nvme-ssh root@192.168.1.1 keep` (preserves `/srv`, `/home`, and restores backup; pass `fresh` for clean start).
  4. Flip DIP back to eMMC (`A=0, B=1, C=1, D=0`) & boot.

### Factory Reset & Disaster Recovery
* **Safe native-NVMe factory reset (on `bpir3`):** `bpi-r3-factory-reset.sh [--keep-wg] [--yes]` — restores `/usr/share/bpi-r3/pristine-etc-config.tar.gz` + `golden-files.tar.gz`, preserves `/root/.ssh/authorized_keys` & `ubootenv`, runs `bpi-r3-apply-baseline.sh`, and reboots cleanly.
* **Bad kernel rollback (UART `115200 8N1`, 3.3V TTL):** `run usenvme; run loadenv; env set fit openwrt-bpi-r3.itb.bak; run newboot` (or swap `.itb.bak` from SPI-NAND rescue).
* **Stock eMMC bootloader backups (local only, gitignored):** `/home/shuhaib/bpi-r3-nvme-out/stock-emmc-backup/`.

---

## 8. Known Issues, Constraints & Pending Tasks

### Known Issues & Gotchas Solved (Do Not Regress!)
1. **`/root` Permissions vs. OpenSSH `StrictModes`:** OpenWrt rootfs tar extraction can set `/root` to `0775`, causing `sshd` to reject `/root/.ssh/authorized_keys`. `bpi-r3-apply-baseline.sh` explicitly enforces `chmod 750 /root`.
2. **LuCI `uhttpd` `ubus_prefix` After Factory Reset:** Restoring stock `/etc/config/uhttpd` drops `option ubus_prefix '/ubus'`, breaking LuCI JSON-RPC. `bpi-r3-apply-baseline.sh` explicitly sets `uhttpd.main.ubus_prefix='/ubus'`.
3. **Samba4 IPv6 DAD Race at Boot:** `smbd` fails to bind dynamic/tentative IPv6 addresses at boot (`Address not available`) unless `net.ipv6.ip_nonlocal_bind = 1` is set and `/etc/hotplug.d/iface/95-samba4-ipv6` reloads `samba4` on `lan`/`wan6` updates.
4. **Never Enable `samba4.enable_extra_tuning='1'`:** OpenWrt's built-in flag turns on `fake oplocks = Yes`, which risks silent file corruption under simultaneous multi-client writes. Keep it `0` and manage tuning cleanly in `/etc/samba/smb.conf.template`.
5. **Never Use SquashFS `sysupgrade.itb` Directly on NVMe `/boot`:** Frank-W U-Boot loads the full `.itb` into RAM; always pack the 6 MiB kernel+FDT FIT with `openwrt-bpi-r3-nvme.its`.
6. **Hardware Power Rails:** `CN34` (5V/12V) and `VH3.96` (12V) cannot be switched in software without an external MOSFET/relay on a 3.3V GPIO pin.
7. **26-Pin Header is 3.3V Logic Only:** Never connect 5V DS1307 `SDA`/`SCL`/`SQW` without a bidirectional level shifter (or use a native 3.3V DS3231, removing the ZS-042 charging diode if using a non-rechargeable CR2032).
8. **Harmless Boot Messages:** `irqbalance` logs `Cannot change IRQ 131-134 affinity: Operation not permitted` for MT7986 non-migratable SoC IRQs (normal).

### Pending Tasks
1. **User — Configure BSNL FTTH PPPoE & SQM CAKE:** Configure `network.wan` / `wan6` at cutover (or run `bpi-r3-bsnl-sqm.sh`).
2. **User — Run Samba Client Scripts on Windows & Linux Devices:** Test `client-scripts/windows/Mount-BpiR3-Samba.ps1` and `client-scripts/linux/mount-bpir3-samba.sh` using your Samba credentials.
3. **Optional — Inbound Encrypted DNS (AGH `Protocols → Encrypted DNS`):** If you want Android Private DNS / iOS / browsers to connect to `bpir3` over DoT/DoQ/DoH, provision a Let's Encrypt cert via `acme.sh` + Cloudflare DNS-01 and upload/mount it into `/etc/adguardhome/`.
4. **Optional — WireGuard & Aria2 RPC Token:** Initialize WireGuard via `bpi-r3-wg.sh` and set an `aria2` RPC secret token if untrusted devices join the LAN.
5. **Future Hardware — DS3231 RTC:** Wire directly to 3.3V I2C0 and apply the 2-line `sed` switch in `docs/05`.

---

## 9. Repository Layout & Maintenance Guidelines

```text
/home/shuhaib/bpi-r3-nvme-out/          (GitHub: Mr-T-443/bpi-r3-openwrt-nvme)
├── README.md                           # Quick-start index & verification commands
├── SUMMARY.md                          # Comprehensive LLM/developer handover (this file)
├── .gitignore                          # Excludes binaries (.itb/.bin/.fip/.tar.gz), backups & secrets
├── uEnv.txt                            # U-Boot NVMe boot environment & zero-power-save cmdline
├── openwrt-bpi-r3-nvme.its             # 6 MiB kernel+FDT+overlays FIT descriptor
├── mt7986a-bananapi-bpi-r3-pps-sqw.dtso # Optional 1 Hz PPS-GPIO DT overlay
├── .github/workflows/
│   └── release-firmware.yml            # Automated daily stable OpenWrt release detector, builder & publisher
├── scripts/
│   ├── build-firmware.sh               # Three-layer reproducible OpenWrt builder (local & --ci modes)
│   ├── audit-image.sh                  # Automated post-build firmware & secret auditor
│   └── check-openwrt-release.sh        # Stable-only upstream tag detector & duplicate-build guard
├── rebuild-all.sh                      # Compatibility wrapper -> scripts/build-firmware.sh
├── setup-nvme-and-flash.sh             # Initial NVMe prep & eMMC bootloader flash
├── upgrade-nvme-router.sh              # Backups, live .itb/apk updates, SPI-NAND SSH upgrades
├── verify-ntp.py                       # Upstream NTS/NTP server verifier
├── client-scripts/
│   ├── windows/Mount-BpiR3-Samba.ps1   # Windows auto-discovery, CredMan & persistent SMB3 mapper
│   └── linux/mount-bpir3-samba.sh      # Universal Linux CIFS installer & systemd automount script
├── config/
│   ├── diffconfig-25.12.6              # Minimal reproducible OpenWrt .config seed
│   ├── full-25.12.6.config             # Full resolved .config reference
│   └── kernel-nvme-perf.fragment       # Kernel performance, hardening & built-in NVMe fragment
├── configs/                            # Canonical mirror of OpenWrt files/ overlay (secret-free)
│   ├── etc/{avahi,chrony,config,crontabs,hotplug.d,init.d,mosquitto,samba,ssh,sysctl.d,uci-defaults,sysupgrade.conf}
│   ├── root/.ssh/authorized_keys.example
│   └── usr/{local/bin/bpi-r3-*.sh, share/nftables.d/ruleset-post/90-dscp-qos.nft}
└── docs/
    ├── 01-BUILD-ENVIRONMENT-AND-COMPILATION.md
    ├── 02-PACKAGES-KERNEL-AND-OPTIMIZATIONS.md
    ├── 03-DNS-DOH-AND-CHRONY-NTS.md
    ├── 04-WIREGUARD-AND-MQTT-IOT.md
    ├── 05-HARDWARE-POWER-AND-FACTORY-RESET.md
    ├── 06-UPGRADES-MIGRATION-AND-RECOVERY.md
    └── 07-SAMBA-ARIA2-WOL-AND-UTILITIES.md
```

### Maintenance Rules for Future Contributors / AI Agents
1. **Keep Router, Build Tree & Git in Sync:** Any config/script edited on `bpir3` must be mirrored to `/home/shuhaib/openwrt-25.12.6/files/` and `/home/shuhaib/bpi-r3-nvme-out/configs/`, and reflected in `SUMMARY.md`.
2. **Never Commit Secrets or Binaries:** Keep real `passwd`, `smbpasswd`, `secrets.tdb`, `authorized_keys`, `*.key`, `router-backups/`, and compiled `.itb`/`.tar.gz` artifacts out of Git (enforced by `.gitignore`). Always run a secret grep before `git push`.
3. **Never Modify WAN/PPPoE Unless Explicitly Requested:** Preserve user-managed PPPoE configuration across all scripts and factory-reset paths.
4. **Refresh Golden Reset Tarball After Live Changes:** When changing core `/etc` configs on `bpir3`, refresh `/usr/share/bpi-r3/golden-files.tar.gz` so `bpi-r3-factory-reset.sh` stays accurate.
