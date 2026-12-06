# 01 — Build Environment & Compilation Workflow

## 1. Host Prerequisites (`minipc` — Ubuntu 24.04 x86_64)
Required host packages (already installed on `minipc`):
```bash
sudo apt update
sudo apt install -y build-essential clang flex bison g++ gawk gcc-multilib \
  g++-multilib gettext git libncurses-dev libssl-dev python3-setuptools \
  rsync swig unzip zlib1g-dev file wget ccache u-boot-tools device-tree-compiler \
  gcc-aarch64-linux-gnu
```

## 2. Source Tree Architecture
* **Main Git Repository:** `/home/shuhaib/openwrt` (bare/upstream tracking + shared `dl/` cache & `50 GB` `.ccache`).
* **Stable 25.12.6 Worktree:** `/home/shuhaib/openwrt-25.12.6` (detached at official tag `v25.12.6`, Linux `6.12`).
  * Symlinks `/home/shuhaib/openwrt-25.12.6/dl -> /home/shuhaib/openwrt/dl` and `.ccache -> /home/shuhaib/openwrt/.ccache` avoid redownloading sources and maximize compile cache hits.
* **Custom Bootloader Sources (built once, flashed to eMMC):**
  * `/home/shuhaib/u-boot` (Frank-W `2026-07-bpi` branch with MT7986 PCIe Gen3 + NVMe + `bootmenu_default=3`)
  * `/home/shuhaib/mtk-atf` (MediaTek ARM Trusted Firmware `BL2` + `BL31` packaging `u-boot.bin` into `fip.bin`)
* **Project & Artifacts Directory:** `/home/shuhaib/bpi-r3-nvme-out/`

## 3. Reproducing the Build from Scratch (Any Clean Machine or New Release)
```bash
# 1. Create clean worktree on target release tag
git -C /home/shuhaib/openwrt fetch --tags
git -C /home/shuhaib/openwrt worktree add --detach /home/shuhaib/openwrt-25.12.6 v25.12.6
cd /home/shuhaib/openwrt-25.12.6

# 2. Share dl/ & ccache (optional, saves 40+ min)
ln -sfn /home/shuhaib/openwrt/dl dl
ln -sfn /home/shuhaib/openwrt/.ccache .ccache

# 3. Update & install release-pinned feeds
./scripts/feeds update -a
./scripts/feeds install -a

# 4. Apply built-in NVMe + Zero-Power-Saving kernel patch
git apply /home/shuhaib/bpi-r3-nvme-out/config/kernel-6.12-nvme-perf.patch

# 5. Copy canonical custom overlay into files/ and add your local SSH key + MQTT passwd
mkdir -p files
cp -a /home/shuhaib/bpi-r3-nvme-out/configs/* files/
cp ~/.ssh/id_ed25519.pub files/root/.ssh/authorized_keys
# Create files/etc/mosquitto/passwd using mosquitto_passwd -b -c before building (or on router after boot)
chmod +x files/etc/init.d/* files/etc/uci-defaults/* files/etc/hotplug.d/iface/* files/usr/local/bin/*.sh
chmod 600 files/root/.ssh/authorized_keys

# 6. Restore minimal reproducible diffconfig seed & expand
cp /home/shuhaib/bpi-r3-nvme-out/config/diffconfig-25.12.6 .config
make defconfig

# 7. Download & compile
make download -j8
make -j$(($(nproc)+1))

# 8. Package clean 6 MiB NVMe kernel FIT image (no unused squashfs loadable)
cp -v bin/targets/mediatek/filogic/openwrt-mediatek-filogic-bananapi_bpi-r3-* /home/shuhaib/bpi-r3-nvme-out/
mkimage -f /home/shuhaib/bpi-r3-nvme-out/openwrt-bpi-r3-nvme.its /home/shuhaib/bpi-r3-nvme-out/openwrt-bpi-r3-nvme.itb
```

## 4. Fast Incremental Rebuilds

| Change Type | Command (inside `/home/shuhaib/openwrt-25.12.6`) | Time |
|---|---|---|
| Edit files inside `files/` only | `make package/install target/install -j5` | ~30–60 sec |
| Add/remove packages in `.config` | `make defconfig && make -j5` | ~3–10 min |
| Edit kernel config (`config-6.12`) | `make target/linux/compile target/install -j5` then `mkimage -f /home/shuhaib/bpi-r3-nvme-out/openwrt-bpi-r3-nvme.its /home/shuhaib/bpi-r3-nvme-out/openwrt-bpi-r3-nvme.itb` | ~5–8 min |
| Full repeatable rebuild | `/home/shuhaib/bpi-r3-nvme-out/rebuild-all.sh` | ~15–25 min (warm ccache) |

## 5. Saving Config Changes Back to Project Repo
Whenever you run `make menuconfig` or edit `files/`:
```bash
cd /home/shuhaib/openwrt-25.12.6
./scripts/diffconfig.sh > /home/shuhaib/bpi-r3-nvme-out/config/diffconfig-25.12.6
cp -f .config /home/shuhaib/bpi-r3-nvme-out/config/full-25.12.6.config
cp -a files/* /home/shuhaib/bpi-r3-nvme-out/configs/
```
