# 02 — Packages, Kernel Modifications & Performance Optimizations

## 1. Compiler Flags & Kernel Fragment (`config/kernel-nvme-perf.fragment`)
* **Performance & Hardening Compiler Flags (`config/diffconfig-25.12.6`):**
  * `CONFIG_TARGET_OPTIMIZATION="-O2 -pipe -mcpu=cortex-a53+crc+crypto"`
  * `CONFIG_OPENSSL_OPTIMIZE_SPEED=y`, `CONFIG_ZLIB_OPTIMIZE_SPEED=y`
  * `CONFIG_KERNEL_CC_OPTIMIZE_FOR_PERFORMANCE=y`
  * `CONFIG_PKG_CC_STACKPROTECTOR_STRONG=y`, `CONFIG_KERNEL_CC_STACKPROTECTOR_STRONG=y`
  * `CONFIG_PKG_FORTIFY_SOURCE_2=y`, `CONFIG_PKG_RELRO_FULL=y`
* **Merged into `target/linux/mediatek/filogic/config-6.12` via `scripts/build-firmware.sh`:**
  * **Hardening & Performance:** `CONFIG_CC_OPTIMIZE_FOR_PERFORMANCE=y`, `CONFIG_INIT_STACK_ALL_ZERO=y`, `CONFIG_HARDENED_USERCOPY=y`, `CONFIG_PANIC_ON_OOPS=y`, `CONFIG_PANIC_TIMEOUT=5`.
* **Native NVMe Root Boot (Built-In, Zero Initramfs Needed):**
  * `CONFIG_NVME_CORE=y`, `CONFIG_BLK_DEV_NVME=y`, `CONFIG_NVME_HWMON=y`, `# CONFIG_NVME_MULTIPATH is not set`
  * Already built-in on `filogic`: `CONFIG_PCIE_MEDIATEK_GEN3=y`, `CONFIG_EXT4_FS=y`, `CONFIG_I2C_MT65XX=y`, `CONFIG_GPIO_CDEV=y`, `CONFIG_PWM_MEDIATEK=y`.
* **Zero Power-Saving / Zero Throttling:**
  * `CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y` (disabled `POWERSAVE`, `CONSERVATIVE`, `ONDEMAND`, `SCHEDUTIL`, `USERSPACE` default)
  * `CONFIG_PCIEASPM_PERFORMANCE=y` (disabled `PCIEASPM_POWERSAVE` / `SUPERSAVE`)
  * `CONFIG_USB_AUTOSUSPEND_DELAY=-1`
  * `CONFIG_CPU_IDLE`, `CONFIG_SUSPEND`, and `CONFIG_HIBERNATION` all disabled.
* **Custom Kernel Patches (`patches/kernel/` → `target/linux/mediatek/patches-<ver>/`):**
  * `999-net-phy-sfp-hsgq-odi-xpon-ignore-los.patch`: Switches `HSGQ` / `HSGQ-XPON-Stick` and adds `ODI` / `DFP-34X-2C2` in `drivers/net/phy/sfp.c` to `sfp_fixup_ignore_tx_fault_and_los` (`2500base-X`), preventing `sfp1` from dropping when live optical fiber pulls active-HIGH `RX_LOS` low despite EEPROM byte 65 (`0x1c`) advertising inverted LOS. Verified post-build directly against `sfp.ko` ELF relocations in `scripts/audit-image.sh`.

## 2. Kernel Boot Parameters (`/boot/uEnv.txt`)
```text
fit=openwrt-bpi-r3.itb
root=/dev/nvme0n1p2 rootfstype=ext4 rootwait rw
bootopts=console=ttyS0,115200n1 pci=pcie_bus_perf pcie_aspm=performance nvme_core.default_ps_max_latency_us=0 usbcore.autosuspend=-1 fstools_overlay_name=nvme_native_no_overlay
```
* `pci=pcie_bus_perf pcie_aspm=performance`: Maximizes PCIe payload/read sizes and disables L0s/L1 link sleep.
* `nvme_core.default_ps_max_latency_us=0`: Disables NVMe APST power state sleep on the WD Blue SN550.
* `usbcore.autosuspend=-1`: Prevents USB-to-serial / storage / Ethernet dongles from suspending.
* `fstools_overlay_name=nvme_native_no_overlay`: Ensures `mount_root` mounts `/dev/nvme0n1p2` natively read-write and never attaches SPI-NAND's `rootfs_data` overlay.

## 3. Boot-Time Hardware Performance Daemon (`/etc/init.d/bpi-r3-perf`, `START=12`)
Runs automatically on every boot:
1. Forces `scaling_governor=performance` (if exposed).
2. Forces `/sys/module/pcie_aspm/parameters/policy=performance`.
3. Forces `power/control=on` across all PCIe, NVMe, USB, and network devices.
4. Tunes NVMe block queue (`/sys/block/nvme0n1/queue`): `scheduler=none`, `add_random=0`, `rq_affinity=2`, `read_ahead_kb=256`, `nr_requests=256`.
5. Disables **Energy-Efficient Ethernet (EEE)** (`ethtool --set-eee <iface> eee off`) on `eth0`, `wan`, `lan1`–`lan4`, `sfp1`, `sfp2`.
6. Disables `usbcore` autosuspend (`-1`).

## 4. Sysctl Network, RAM & NVMe Tuning (`/etc/sysctl.d/99-bpi-r3-opt.conf`)
* **Network:** `default_qdisc=fq_codel`, `tcp_congestion_control=bbr`, `tcp_mtu_probing=1`, `tcp_fastopen=3`, `tcp_ecn=1`, `tcp_tw_reuse=1`, `tcp_slow_start_after_idle=0`, `rmem_max/wmem_max=16 MiB`, `netdev_max_backlog=4096`, `netdev_budget=600`, `somaxconn=2048`, `rp_filter=2` (loose RPF for multi-tunnel WireGuard/PBR), `nf_conntrack_max=65536`, `nf_conntrack_acct=1`.
* **RAM & NVMe:** `vm.swappiness=1`, `vm.vfs_cache_pressure=50` (keeps ext4 metadata hot in 2 GB RAM), `vm.dirty_background_ratio=5`, `vm.dirty_ratio=15`, `vm.dirty_writeback_centisecs=1500`, `vm.dirty_expire_centisecs=3000`.
* **Weekly SSD TRIM (`/etc/crontabs/root`):** Sunday 5:30 AM IST runs `/sbin/fstrim -v /`.

## 5. Lean Package Architecture (`367` Packages Baked in `releases/latest/`)
* **Explicitly Stripped:** `dropbear`, `collectd`, `luci-app-statistics`, `rrdtool1`, `librrd1`, `https-dns-proxy`, `luci-app-https-dns-proxy`, `hd-idle` / `luci-app-hd-idle`, `mwan3`, `lm-sensors-detect` (removes Perl), `bluez`, target `python3`, onboard Wi-Fi stack (`wpad*`, `hostapd*`, `mt7915e`/`mt7986-firmware`, `mac80211`, `cfg80211`, `wifi-scripts`, `wireless-regdb`), unused filesystems (`btrfs`, `f2fs`, `ntfs-3g`, `ata-ahci`).
* **Core Included Suites:**
  * **SSH:** `openssh-server`, `openssh-client`, `openssh-sftp-server`, `openssh-keygen`, `openssh-sftp-avahi-service`, `rsync`, `sshfs` (zero Dropbear).
  * **DNS & Time:** `adguardhome` (`1.0.1-r1`, `golang1.27`), `dnsmasq-full` (DNSSEC + nftset), `chrony-nts`, `avahi-dbus-daemon`, `avahi-utils`, `kmod-rtc-ds1307`, `kmod-pps-gpio`, `pps-tools`.
  * **MQTT IoT:** `mosquitto-ssl` (WebSockets `libwebsockets`, `mosquitto_passwd`, `mosquitto_ctrl`, dynamic security), `mosquitto-client-ssl`.
  * **VPN & QoS:** `wireguard-tools`, `kmod-wireguard`, `luci-proto-wireguard`, `qrencode`, `pbr`, `luci-app-pbr`, `sqm-scripts`, `luci-app-sqm`, `kmod-sched-cake`, `kmod-tcp-bbr`, `irqbalance`, `kmod-crypto-hw-safexcel`.
  * **Hardware & Storage:** `gpiod-tools`, `i2c-tools`, `kmod-spi-dev`, `kmod-w1*`, `kmod-hwmon-pwmfan`, `lm-sensors`, `sysfsutils`, `picocom`, `ser2net`, `nvme-cli`, `smartmontools`, `fstrim`, `parted`, `gdisk`, `e2fsprogs`, `dosfstools`, `fio`, `ethtool`, `pciutils`, `usbutils`.
  * **Services & Admin:** `luci`, `nlbwmon`, `luci-app-nlbwmon`, `vnstat2`, `luci-app-vnstat2`, `etherwake`, `luci-app-wol`, `samba4-server`, `wsdd2`, `aria2-openssl`, `ariang`, `ttyd`, `luci-app-ttyd`, `cloudflared`, `ddns-scripts-cloudflare`, `btop`, `htop`, `ncdu`, `tmux`, `nano`, `bash`, `jq`, `tcpdump`, `iperf3`, `mtr-nojson`, `iftop`, `bind-dig`.
