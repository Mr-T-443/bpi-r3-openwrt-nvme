# 06 — Upgrades, Migration & Disaster Recovery

## 1. Native In-Place NVMe Upgrades (LuCI & CLI)

This firmware embeds `/lib/upgrade/zz-nvme-bpi-r3.sh`, which hooks into OpenWrt's standard `sysupgrade` pipeline **only when booted natively from `/dev/nvme0n1`** (leaving SPI-NAND, SD, and eMMC rescue modes on stock `fit_do_upgrade`).

Each GitHub Release publishes `openwrt-<ver>-mediatek-filogic-bananapi_bpi-r3-nvme-sysupgrade.tar`, which packages:
* `nvme-sysupgrade/openwrt-bpi-r3-nvme.itb` (lean kernel + DTB + overlays FIT)
* `nvme-sysupgrade/rootfs.tar.gz` (full rootfs with all custom packages & configs)
* `nvme-sysupgrade/uEnv.txt` (NVMe boot parameters)
* `nvme-sysupgrade/SHA256SUMS` (internal integrity manifest)
* Official OpenWrt `fwtool` device compatibility metadata (`bananapi,bpi-r3`, `compat_version`)

### Method A — LuCI Web Interface
1. Download `openwrt-<ver>-mediatek-filogic-bananapi_bpi-r3-nvme-sysupgrade.tar` and verify its checksum against `SHA256SUMS`.
2. Open **LuCI → System → Backup / Flash Firmware → Flash new firmware image**.
3. Upload the `.tar` file with **Keep settings** checked and proceed.

### Method B — On-Router Attended-Style CLI (`bpi-r3-upgrade.sh`)
Because official OpenWrt Attended Sysupgrade (`sysupgrade.openwrt.org` / `owut`) builds images with `CONFIG_NVME_CORE=m` (which cannot boot `root=/dev/nvme0n1p2`), use `bpi-r3-upgrade.sh` backed by our GitHub Releases:

```sh
bpi-r3-upgrade.sh check                 # Compare installed release against latest GitHub Release
bpi-r3-upgrade.sh list                  # List previous & latest releases (for upgrade or rollback)
bpi-r3-upgrade.sh install               # Download latest, verify SHA-256, run sysupgrade -T, and upgrade
bpi-r3-upgrade.sh install v25.12.6      # Upgrade or roll back to a specific release tag
```

### Method C — Direct CLI `sysupgrade` or Host Script
```sh
# Directly on the router:
sysupgrade /tmp/openwrt-25.12.6-mediatek-filogic-bananapi_bpi-r3-nvme-sysupgrade.tar

# Or from a workstation (takes a local backup first):
./upgrade-nvme-router.sh --sysupgrade root@bpir3.lan
```

### What Is Preserved Automatically
* **Persistent NVMe User Data:** `/srv`, `/home`, and `/data` on `/dev/nvme0n1p2` are never deleted during `sysupgrade`.
* **Router & Service Configurations (`/etc/sysupgrade.conf`):** `/etc/config/*` (network, PPPoE credentials, VLANs, firewall, DHCP, `https-dns-proxy`, `samba4`, `ttyd`, `irqbalance`, `fstab`), `/etc/hosts`, `/etc/passwd`, `/etc/group`, `/etc/shadow`, `/etc/ssh/`, `/root/.ssh/`, `/etc/samba/*`, `/etc/chrony/*`, `/etc/avahi/`, `/etc/crontabs/`, `/etc/sysctl.d/99-bpi-r3-opt.conf`, and `/usr/share/bpi-r3/`.
* **Kernel Rollback Backup:** Previous `/boot/openwrt-bpi-r3.itb` is copied to `/boot/openwrt-bpi-r3.itb.bak` before replacement.
* **Zero Onboard Flash Writes:** Neither eMMC nor SPI-NAND is modified during NVMe upgrades.

---

## 2. Routine Package Updates (`apk`)

Within the same stable release (e.g., `25.12.6`), minor userland package updates can be applied live:
```sh
apk update && apk upgrade && sync
```
For new stable OpenWrt point releases (e.g., `25.12.6` → `25.12.7`) or major series upgrades, always prefer a full `nvme-sysupgrade.tar` upgrade so kernel modules, built-in NVMe drivers, and packages stay ABI-matched.

---

## 3. Upgrade Limitations & Compatibility Notes

1. **Do NOT upload `squashfs-sysupgrade.itb` while booted on NVMe:** `zz-nvme-bpi-r3.sh` explicitly rejects `squashfs-sysupgrade.itb` when booted from `/dev/nvme0n1` to prevent breaking your NVMe layout. Always use `*-nvme-sysupgrade.tar`.
2. **Stock `owut` / OpenWrt ImageBuilder Incompatible:** Stock OpenWrt builds compile NVMe as a loadable module (`CONFIG_NVME_CORE=m`) and lack `/lib/upgrade/zz-nvme-bpi-r3.sh`. Always upgrade from this repository's GitHub Releases or local `scripts/build-firmware.sh` builds.
3. **Major `compat_version` Changes:** If a future upstream OpenWrt release bumps `DEVICE_COMPAT_VERSION` for `bananapi_bpi-r3` (e.g., interface rename), `fwtool` will notify you to upgrade without keeping incompatible config (`sysupgrade -n` / `bpi-r3-upgrade.sh install <tag> --fresh`). `/srv` data remains untouched in all modes.
4. **Bootloader Untouched:** Your eMMC `BL2` + Frank-W NVMe `U-Boot FIP` does **not** need reflashing across OpenWrt releases.

---

## 4. Rollback & Disaster Recovery

### DIP Switch Reference (`0` = angled down toward PCB, `1` = upright)
| Boot Media | A | B | C | D | Use Case |
|---|---|---|---|---|---|
| **eMMC → Native NVMe** | `0` | `1` | `1` | `0` | **Normal operation** (boots `/dev/nvme0n1p1` + `p2`) |
| **SPI-NAND (Stock OpenWrt)** | `1` | `0` | `1` | `0` | **Instant hardware rescue** & offline NVMe recovery |
| **SD Card** | `1` | `1` | `0` | `0` | Secondary recovery media (`sdcard.img.gz`) |

### Scenario A — Roll Back to a Previous Release
All previous validated releases remain published on GitHub Releases. While booted normally:
```sh
bpi-r3-upgrade.sh list
bpi-r3-upgrade.sh install v25.12.6
```

### Scenario B — Bad Kernel Won't Boot
* **With UART (`115200 8N1`, 3.3V USB-TTL):** Interrupt U-Boot and boot the automatic `.bak` copy:
  ```text
  run usenvme; run loadenv; env set fit openwrt-bpi-r3.itb.bak; run newboot
  ```
* **Without UART:** Flip DIP to **SPI-NAND (`A=1, B=0, C=1, D=0`)**, SSH in, and restore `.itb.bak`:
  ```sh
  mount /dev/nvme0n1p1 /mnt && cp -f /mnt/openwrt-bpi-r3.itb.bak /mnt/openwrt-bpi-r3.itb && umount /mnt
  ```

### Scenario C — Full NVMe OS Recovery via SPI-NAND Rescue
1. Flip DIP switches to SPI-NAND (`A=1, B=0, C=1, D=0`) and boot.
2. Ensure NVMe tools are available on rescue (`apk add kmod-nvme kmod-fs-vfat kmod-nls-cp437 kmod-nls-iso8859-1 tar` or `opkg install ...`, then `modprobe nvme`).
3. Run from your workstation:
   ```bash
   ./upgrade-nvme-router.sh --upgrade-nvme-ssh root@192.168.1.1 keep
   ```
4. Flip DIP switches back to eMMC (`A=0, B=1, C=1, D=0`) and reboot.
