# 06 — Upgrades, Migrating to Future Releases & Disaster Recovery

## 1. Routine Updates (Staying on `25.12.6`)

### A. Live Package & Security Updates (~30 sec, Zero Reboot Usually)
Because `v25.12.6` is an official stable release with a frozen kernel ABI, `apk` updates work reliably:
```bash
cd /home/shuhaib/bpi-r3-nvme-out
./upgrade-nvme-router.sh --packages root@bpir3.lan
```
(Automatically takes a timestamped `sysupgrade -b` backup to `router-backups/` first.)

### B. Updating Kernel, DTB, or Boot Arguments Live (~15 sec, With `.bak` Rollback)
```bash
cd /home/shuhaib/bpi-r3-nvme-out
./upgrade-nvme-router.sh --kernel root@bpir3.lan
```
Uploads `openwrt-bpi-r3-nvme.itb` + `uEnv.txt` to `/boot/`, verifies SHA-256, copies the old working kernel to `/boot/openwrt-bpi-r3.itb.bak`, syncs the RTC, and prompts to reboot.

---

## 2. Migrating to a Newer Official Stable Release (e.g., `25.12.7` or `26.x`)
Your eMMC bootloader (`BL2` + Frank-W NVMe `U-Boot`) **does not need to be reflashed** when upgrading OpenWrt versions.

### Step 1 — Compile the New Release on `minipc`
Use the three-layer builder (`scripts/build-firmware.sh`) which automatically creates a clean disposable worktree, fetches `openwrt-25.12` feeds, merges `config/kernel-nvme-perf.fragment`, combines `configs/` + `/home/shuhaib/.bpi-r3-secrets/`, compiles, packs `openwrt-bpi-r3-nvme.itb`, and audits `releases/latest/`:
```bash
cd /home/shuhaib/bpi-r3-nvme-out
./scripts/build-firmware.sh --tag v25.12.7 --clean-worktree
```

### Step 2 — Deploy Cleanly to BPI-R3 NVMe (No USB Enclosure Needed!)
1. **Back up your live router configs first** (while booted on NVMe):
   ```bash
   cd /home/shuhaib/bpi-r3-nvme-out
   ./upgrade-nvme-router.sh --backup root@bpir3.lan
   ```
2. **Power off BPI-R3 and flip DIP switches to SPI-NAND Rescue:** **`A=1, B=0, C=1, D=0`**, then power on.
3. **Ensure `kmod-nvme` + GNU `tar` are present on SPI-NAND rescue** (one-time; stock OpenWrt `24.10.x` SPI-NAND uses `opkg`, newer `25.12+` uses `apk`):
   ```bash
   ssh root@192.168.1.1 'if command -v opkg >/dev/null; then opkg update && opkg install kmod-nvme kmod-fs-vfat kmod-nls-cp437 kmod-nls-iso8859-1 tar; else apk update && apk add kmod-nvme kmod-fs-vfat kmod-nls-cp437 kmod-nls-iso8859-1 tar; fi && modprobe nvme'
   ```
4. **Run the spotless NVMe rootfs + kernel upgrade over SSH** (preserves `/srv`, `/home`, and restores `latest-backup.tar.gz`, OR pass `fresh` for a clean start without restoring old configs):
   ```bash
   # Keep existing PPPoE/WireGuard/MQTT configs:
   ./upgrade-nvme-router.sh --upgrade-nvme-ssh root@192.168.1.1 keep

   # OR clean fresh install (recommended when jumping SNAPSHOT -> 25.12.6 Stable):
   ./upgrade-nvme-router.sh --upgrade-nvme-ssh root@192.168.1.1 fresh
   ```
5. **Power off, flip DIP switches back to eMMC (`A=0, B=1, C=1, D=0`), and power on** into the new stable release!

---

## 3. Troubleshooting & Disaster Recovery

### DIP Switch Reference (`0` = angled down toward PCB, `1` = upright)
| Boot Media | A | B | C | D | Use Case |
|---|---|---|---|---|---|
| **eMMC → Native NVMe** | `0` | `1` | `1` | `0` | **Normal daily operation** (boots `/dev/nvme0n1p1` + `p2`) |
| **SPI-NAND (Stock OpenWrt)** | `1` | `0` | `1` | `0` | **Instant hardware rescue** & spotless NVMe rootfs swaps |
| **SD Card** | `1` | `1` | `0` | `0` | Secondary recovery media |

### Scenario A — Bad Kernel Update Won't Boot
* **With UART (`115200 8N1`, 3.3V USB-TTL only):** Interrupt U-Boot menu and run:
  ```text
  run usenvme; run loadenv; env set fit openwrt-bpi-r3.itb.bak; run newboot
  ```
* **Without UART:** Flip DIP to **SPI-NAND (`A=1, B=0, C=1, D=0`)**, SSH in, mount `/dev/nvme0n1p1`, and swap back:
  ```bash
  mount /dev/nvme0n1p1 /mnt && cp -f /mnt/openwrt-bpi-r3.itb.bak /mnt/openwrt-bpi-r3.itb && umount /mnt
  ```

### Scenario B — Restore Original Stock eMMC Bootloader
Original byte-for-byte backups are saved in `/home/shuhaib/bpi-r3-nvme-out/stock-emmc-backup/`:
```bash
# While booted on SPI-NAND rescue:
scp -O stock-emmc-backup/stock_emmc_bl2.img stock-emmc-backup/stock_emmc_fip.bin root@192.168.1.1:/tmp/
ssh root@192.168.1.1 '
  echo 0 > /sys/block/mmcblk0boot0/force_ro
  dd if=/tmp/stock_emmc_bl2.img of=/dev/mmcblk0boot0 conv=notrunc,fsync
  echo 1 > /sys/block/mmcblk0boot0/force_ro
  dd if=/tmp/stock_emmc_fip.bin of=/dev/mmcblk0p3 conv=notrunc,fsync
  sync
'
```
