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
* **Disposable Build Worktree:** `/home/shuhaib/openwrt-build-v25.12.6` (detached at official tag `v25.12.6`, Linux `6.12`).
  * Symlinks `/home/shuhaib/openwrt-build-v25.12.6/dl -> /home/shuhaib/openwrt/dl` and `.ccache -> /home/shuhaib/openwrt/.ccache` avoid redownloading sources and maximize compile cache hits.
* **Three-Layer Build & Audit Pipeline:**
  * `scripts/build-firmware.sh` — creates/refreshes the disposable worktree, updates `openwrt-25.12` feeds, merges `config/kernel-nvme-perf.fragment`, combines `configs/` + local `/home/shuhaib/.bpi-r3-secrets/`, compiles with `-j5`, packs `openwrt-bpi-r3-nvme.itb`, writes `releases/<tag>-<timestamp>/` (symlinked at `releases/latest`), and runs `scripts/audit-image.sh`.
* **Custom Bootloader Sources (built once, flashed to eMMC):**
  * `/home/shuhaib/u-boot` (Frank-W `2026-07-bpi` branch with MT7986 PCIe Gen3 + NVMe + `bootmenu_default=3`)
  * `/home/shuhaib/mtk-atf` (MediaTek ARM Trusted Firmware `BL2` + `BL31` packaging `u-boot.bin` into `fip.bin`)
* **Project & Artifacts Directory:** `/home/shuhaib/bpi-r3-nvme-out/` (releases in `releases/latest/`).

## 3. Reproducing the Build from Scratch (Recommended Three-Layer Script)
```bash
cd /home/shuhaib/bpi-r3-nvme-out

# Full clean build with local ~/.bpi-r3-secrets/ overlay + automated audit
./scripts/build-firmware.sh --tag v25.12.6 --clean-worktree

# Public / sanitized build without private credentials
./scripts/build-firmware.sh --no-secrets

# Re-run post-build audit independently
./scripts/audit-image.sh /home/shuhaib/bpi-r3-nvme-out/releases/latest --expect-secrets
```

## 4. Fast Incremental Rebuilds

| Change Type | Command (inside `/home/shuhaib/openwrt-build-v25.12.6`) | Time |
|---|---|---|
| Edit files inside `files/` only | `make package/install target/install -j5` | ~30–60 sec |
| Add/remove packages in `.config` | `make defconfig && make -j5` | ~3–10 min |
| Edit kernel config (`config-6.12`) | `make target/linux/compile target/install -j5` | ~5–8 min |
| Full repeatable rebuild (reuse worktree) | `./scripts/build-firmware.sh --tag v25.12.6` | ~15–25 min (warm ccache) |

## 5. Saving Config Changes Back to Project Repo
Whenever you run `make menuconfig` or edit `files/`:
```bash
cd /home/shuhaib/openwrt-build-v25.12.6
./scripts/diffconfig.sh > /home/shuhaib/bpi-r3-nvme-out/config/diffconfig-25.12.6
cp -f .config /home/shuhaib/bpi-r3-nvme-out/config/full-25.12.6.config
```

## 6. Automated GitHub Actions CI & Releases
* **Workflow:** `.github/workflows/release-firmware.yml` (runs daily at `04:00 UTC` + manual `workflow_dispatch`).
* **Detection & Deduplication:** `scripts/check-openwrt-release.sh` queries upstream OpenWrt tags, filters strictly for stable `vX.Y.Z` tags (`>= v25.12.6`, excluding snapshots and RCs), and skips the build whenever a GitHub Release already exists for that version.
* **Public Build Mode:** CI invokes `./scripts/build-firmware.sh --ci --tag <tag>` (shallow clone, `--no-secrets`, `4G` ccache, `scripts/audit-image.sh --expect-no-secrets` hard gate) and publishes verified firmware files + `SHA256SUMS` + `build-provenance.txt` to GitHub Releases.
