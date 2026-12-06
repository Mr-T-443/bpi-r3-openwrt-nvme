#!/usr/bin/env bash
# One-command repeatable OpenWrt 25.12.6 Stable rebuild script for Banana Pi BPI-R3 Native NVMe
# Uses 50 GB shared ccache + all CPU cores + preserves NVMe/Zero-Power-Save kernel config & files/ overlay.
# Usage:
#   ./rebuild-all.sh           # Rebuild OpenWrt 25.12.6 Stable (fast with ccache)
#   ./rebuild-all.sh --pull    # Update feeds before rebuilding

set -euo pipefail

OPENWRT_DIR="/home/shuhaib/openwrt-25.12.6"
OUT_DIR="/home/shuhaib/bpi-r3-nvme-out"
STAMP="$(date +%Y%m%d-%H%M%S)"
JOBS="$(( $(nproc) + 1 ))"

cd "$OPENWRT_DIR"

cp -f .config "${OUT_DIR}/openwrt-25.12.6.config.bak"
mkdir -p "${OUT_DIR}/configs"
cp -a files/* "${OUT_DIR}/configs/"

if [[ "${1:-}" == "--pull" ]]; then
	echo "=== Updating OpenWrt 25.12.6 feeds ==="
	./scripts/feeds update -a
	./scripts/feeds install -a
fi

# Ensure built-in NVMe + zero-power-save kernel config remains intact
KCFG=$(ls -1 target/linux/mediatek/filogic/config-6.* | sort -V | tail -n 1)
for opt in \
	"CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y" \
	"CONFIG_PCIEASPM_PERFORMANCE=y" \
	"CONFIG_USB_AUTOSUSPEND_DELAY=-1" \
	"CONFIG_BLK_DEV_NVME=y" \
	"CONFIG_NVME_CORE=y" \
	"CONFIG_NVME_HWMON=y" \
	"# CONFIG_NVME_MULTIPATH is not set"; do
	key=$(echo "$opt" | sed 's/^# //; s/=.*//; s/ is not set//')
	if ! grep -q "$key" "$KCFG"; then
		echo "$opt" >> "$KCFG"
	fi
done

make defconfig
sed -i 's/^CONFIG_TARGET_ROOTFS_INITRAMFS=y/# CONFIG_TARGET_ROOTFS_INITRAMFS is not set/' .config
make defconfig

echo "=== Downloading sources (-j8) ==="
make download -j8
echo "=== Building OpenWrt 25.12.6 Stable (-j${JOBS} with 50 GB ccache) ==="
make -j"${JOBS}"

mkdir -p "${OUT_DIR}/archive"
for f in "${OUT_DIR}"/openwrt-mediatek-filogic-bananapi_bpi-r3-* "${OUT_DIR}/openwrt-bpi-r3-nvme.itb"; do
	[[ -e "$f" ]] && mv "$f" "${OUT_DIR}/archive/$(basename "$f").${STAMP}" || true
done

cp -v bin/targets/mediatek/filogic/openwrt-mediatek-filogic-bananapi_bpi-r3-* "${OUT_DIR}/"
mkimage -f "${OUT_DIR}/openwrt-bpi-r3-nvme.its" "${OUT_DIR}/openwrt-bpi-r3-nvme.itb"

echo "=== Rebuild 25.12.6 Stable Complete (${STAMP}) ==="
CCACHE_DIR="${OPENWRT_DIR}/.ccache" ccache -s | grep -E "Hits:|Misses:|Cache size"
ls -lh "${OUT_DIR}/openwrt-bpi-r3-nvme.itb" "${OUT_DIR}"/openwrt-mediatek-filogic-bananapi_bpi-r3-*
