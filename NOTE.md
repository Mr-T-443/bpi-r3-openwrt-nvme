# Native NVMe Recovery, Factory Reset & Upgrade Guide

This note documents the `2026-12-18` recovery incident on OpenWrt `25.12.6` (Banana Pi BPI-R3 native NVMe), the hardening fixes applied in commit `ab7c3d2`, and the recommended procedures for future factory resets and upgrades.

---

## 1. What Caused the Incident

1. **Missing `/etc/config/*` files:** Only `dhcp` (without a `config dnsmasq` section), `fstab`, `network`, `system`, `ubihealthd`, and `ubootenv` remained in `/etc/config/`. Core configs (`firewall`, `uhttpd`, `luci`, `https-dns-proxy`, `samba4`, `mosquitto`, `chrony`, `ttyd`, etc.) were missing.
   - LuCI (`uhttpd` on `:80`) and DNS (`dnsmasq` on `:53`) did not start.
   - Leftover custom state (`AdGuardHome` setup wizard on `:3000`, `table inet fw4` + `table inet dscp_qos` dropping LAN packets with `Operation not permitted`) locked out LAN access.
2. **Stale/incomplete factory snapshot:** `/usr/share/bpi-r3/pristine-etc-config.tar.gz` was only `1,126` bytes and captured only those 5 stripped files, because `99-bpi-r3-nvme-opt` only created the snapshot if the file did not already exist.
3. **Aborted baseline setup:** `bpi-r3-apply-baseline.sh` runs under `set -e` and failed on `uci set dhcp.@dnsmasq[0].port='53'` when `config dnsmasq` was missing.
4. **Upgrade carryover trap:** `/etc/sysupgrade.conf` preserved all of `/usr/share/bpi-r3/`, so a normal `sysupgrade` (without `-n`) would have carried both the broken `/etc/config/` and the broken `pristine-etc-config.tar.gz` forward into the next build.

### Resolution
Flashed the verified local `openwrt-25.12.6-mediatek-filogic-bananapi_bpi-r3-nvme-sysupgrade.tar` with `sysupgrade -v -n`, which replaced `/` cleanly while preserving `/srv`, `/home`, `/data`, and `/etc/config/ubootenv`. All 21 `/etc/config/*` files, core services (`uhttpd`, `dnsmasq`, `https-dns-proxy`, `sshd`, `ttyd`, `smbd`, `wsdd2`, `mosquitto`, `chronyd`, `odhcpd`, `odhcp6c`), and fresh factory snapshots (`pristine-etc-config.tar.gz`, `golden-files.tar.gz`) were restored.

---

## 2. Hardening Fixes Applied (`ab7c3d2`)

| File | Fix |
|---|---|
| `configs/etc/sysupgrade.conf` | Replaced `/usr/share/bpi-r3/` with `/usr/share/bpi-r3/root.shadow.hash` so stale/broken snapshots are not preserved across upgrades. |
| `configs/lib/upgrade/zz-nvme-bpi-r3.sh` | Captures a validated `pristine-etc-config.tar.gz` from the **new** `rootfs.tar.gz` before overlaying user backups, refreshing the factory snapshot on every upgrade (even when upgrading from an older image). |
| `configs/etc/uci-defaults/99-bpi-r3-nvme-opt` | Validates `etc/config` (`dhcp` with `config dnsmasq`, `firewall`, `uhttpd`) before creating snapshots and writes `pristine-etc-config.tar.gz` / `golden-files.tar.gz` atomically via `.tmp`. |
| `configs/usr/local/bin/bpi-r3-factory-reset.sh` | Extracts and validates `pristine-etc-config.tar.gz` (and checks `golden-files.tar.gz` integrity) in `/tmp/bpi-r3-snap-check.$$` **before** running `rm -rf /etc/config/*`. Aborts cleanly without touching `/etc/config/` if invalid. |
| `configs/usr/local/bin/bpi-r3-apply-baseline.sh` | Guards `uhttpd.main`, `system.@system[0]`, `system.ntp`, `dhcp.@dnsmasq[0]`, `dhcp.lan`, and `firewall.@defaults[0]` so a missing UCI section logs a warning instead of aborting under `set -e`. |

> **Note:** Commit `ab7c3d2` takes effect on the router once you rebuild (e.g. GitHub Actions `workflow_dispatch` with `force_rebuild: true`) and flash the updated image.

---

## 3. Best Way to Factory Reset

Do **not** use stock OpenWrt `firstboot` on this build — it is for SquashFS + `/overlay`, not a flat native NVMe `ext4` rootfs.

### Option A — Quick config reset (keeps `/srv`, SSH keys, root password, Samba auth, `ubootenv`)
```sh
bpi-r3-factory-reset.sh
```
With commit `ab7c3d2` installed, this validates the factory snapshot before wiping `/etc/config/*` and aborts safely if anything is missing or corrupt.

### Option B — Guaranteed clean reset (fresh OS + configs; still preserves `/srv`, `/home`, `/data`, `ubootenv`)
```sh
# From GitHub Releases:
bpi-r3-upgrade.sh install v25.12.6 --fresh

# Or from a local tarball:
sysupgrade -T -n /tmp/openwrt-*-bananapi_bpi-r3-nvme-sysupgrade.tar
sysupgrade -n /tmp/openwrt-*-bananapi_bpi-r3-nvme-sysupgrade.tar
```
After reboot, re-apply only what you need (root password via `passwd`, WAN/PPPoE, Samba password).

---

## 4. Best Way to Upgrade (e.g. `25.12.7` or Custom Feature Builds)

1. **Bake extra packages into the image** (`config/packages.json`) instead of ad-hoc `apk add`. `sysupgrade` replaces `/` and drops ad-hoc packages (for example, `aria2` being absent causes `/srv/downloads` to show a numeric UID like `6800`).
2. **Always use the NVMe bundle:** `openwrt-*-bananapi_bpi-r3-nvme-sysupgrade.tar` (never `squashfs-sysupgrade.itb`).
3. **Back up configs first:**
   ```sh
   sysupgrade -b - > backup.tar.gz
   # or from your PC:
   ./upgrade-nvme-router.sh --backup root@bpir3.lan
   ```
4. **Upgrade:**
   - **Routine upgrade (keep configs & `/srv`):**
     ```sh
     bpi-r3-upgrade.sh install v25.12.7
     # or locally:
     sysupgrade -T /tmp/<fw>.tar && sysupgrade /tmp/<fw>.tar
     ```
   - **Major config/feature overhaul (fresh configs, still keep `/srv`):**
     ```sh
     bpi-r3-upgrade.sh install v25.12.7 --fresh
     # or locally:
     sysupgrade -T -n /tmp/<fw>.tar && sysupgrade -n /tmp/<fw>.tar
     ```
     Then selectively restore only needed settings (PPPoE/WAN, root password, Samba password) from `backup.tar.gz` instead of blindly restoring all of `/etc/config/`.
5. **Reboots:** Always use `reboot` or `bpi-r3-safe-reboot.sh` instead of pulling power to avoid dirty flags on `/dev/nvme0n1p1` (`/boot`, FAT32) and `/dev/nvme0n1p2` (`ext4`). Consider including `dosfstools` in the image if you want `fsck.vfat` available on the router.

---

## 5. Rollback & Recovery Safety Nets

- **Kernel rollback:** Every NVMe upgrade saves `/boot/openwrt-bpi-r3.itb.bak` and `/boot/uEnv.txt.bak`:
  ```sh
  bpi-r3-upgrade.sh rollback-kernel
  reboot
  ```
- **UART console settings:** `115200` baud, `8N1`, flow control `None`, **3.3V** logic only (`GND-GND`, `TX-RX`, `RX-TX`).
- **Onboard rescue:** SPI-NAND (`ubi0`) and eMMC (`mmcblk0p5`) remain independent of NVMe (`/dev/nvme0n1`).
- **Fast recovery upload without working DNS/DHCP:** If `br-lan` is up but blocked by broken `nftables`, use UART to run `nft flush ruleset`, add a temporary link-local IP (matching the PC adapter's `169.254.x.x/16`), stream the verified tarball via `socat`/`nc` over Ethernet, verify `sha256sum`, and run `sysupgrade -T -n` + `sysupgrade -n`.
