#!/usr/bin/env bash
# Prepare NVMe SSD for native OpenWrt boot AND/OR flash custom NVMe-enabled BL2+FIP to BPI-R3 eMMC.
# Usage:
#   ./setup-nvme-and-flash.sh --status
#   ./setup-nvme-and-flash.sh --prepare-nvme /dev/sdX           # Local USB-to-NVMe enclosure on minipc
#   ./setup-nvme-and-flash.sh --prepare-nvme-ssh root@192.168.1.1  # NVMe already installed inside BPI-R3
#   ./setup-nvme-and-flash.sh --flash-emmc root@192.168.1.1     # Flash custom NVMe BL2+FIP to eMMC

set -euo pipefail

OUT_DIR="/home/shuhaib/bpi-r3-nvme-out"
BL2_IMG="${OUT_DIR}/bpi-r3_emmc_bl2.img"
FIP_BIN="${OUT_DIR}/bpi-r3_emmc_fip.bin"
UENV_TXT="${OUT_DIR}/uEnv.txt"

find_artifacts() {
	ITB_SRC=$(ls -1t "${OUT_DIR}/openwrt-bpi-r3-nvme.itb" "${OUT_DIR}"/openwrt-mediatek-filogic-bananapi_bpi-r3-squashfs-sysupgrade.itb 2>/dev/null | head -n 1 || true)
	ROOTFS_SRC=$(ls -1t "${OUT_DIR}"/openwrt-mediatek-filogic-bananapi_bpi-r3-rootfs.tar.gz 2>/dev/null | head -n 1 || true)
}

part_path() {
	local dev="$1" num="$2"
	if [[ "$dev" =~ [0-9]$ ]]; then
		echo "${dev}p${num}"
	else
		echo "${dev}${num}"
	fi
}

prepare_nvme() {
	local dev="$1"
	find_artifacts
	[[ -b "$dev" ]] || { echo "ERROR: $dev is not a block device."; exit 1; }
	[[ -f "$ITB_SRC" ]] || { echo "ERROR: OpenWrt .itb not found in ${OUT_DIR}."; exit 1; }
	[[ -f "$ROOTFS_SRC" ]] || { echo "ERROR: OpenWrt rootfs.tar.gz not found in ${OUT_DIR}."; exit 1; }
	[[ -f "$UENV_TXT" ]] || { echo "ERROR: uEnv.txt not found in ${OUT_DIR}."; exit 1; }

	# Safety guard: refuse to touch host OS root disk
	local root_src
	root_src=$(findmnt -n -o SOURCE / | sed 's/p\?[0-9]\+$//')
	if [[ "$dev" == "$root_src" ]]; then
		echo "ABORT: $dev is the host OS root disk ($root_src)!"
		exit 1
	fi

	echo "=== Target NVMe device ==="
	lsblk -o NAME,SIZE,MODEL,TRAN,MOUNTPOINTS "$dev"
	echo ""
	echo "This will WIPE $dev and create:"
	echo "  Partition 1: 512 MiB FAT32 (label BPI-BOOT) -> openwrt-bpi-r3.itb + uEnv.txt"
	echo "  Partition 2: Remaining space ext4 (label BPI-ROOT) -> OpenWrt native rootfs"
	read -r -p "Type YES to wipe and populate $dev: " confirm
	[[ "$confirm" == "YES" ]] || { echo "Aborted."; exit 1; }

	for p in $(lsblk -ln -o NAME "$dev" | tail -n +2); do
		sudo umount "/dev/$p" 2>/dev/null || true
	done

	sudo wipefs -a "$dev"
	sudo parted -s "$dev" mklabel gpt
	sudo parted -s "$dev" mkpart BPI-BOOT fat32 1MiB 513MiB
	sudo parted -s "$dev" set 1 esp on
	sudo parted -s "$dev" mkpart BPI-ROOT ext4 513MiB 100%
	sudo partprobe "$dev"
	sleep 2

	local p1 p2 mnt_boot mnt_root
	p1=$(part_path "$dev" 1)
	p2=$(part_path "$dev" 2)

	sudo mkfs.vfat -F 32 -n BPI-BOOT "$p1"
	sudo mkfs.ext4 -F -L BPI-ROOT "$p2"

	mnt_boot=$(mktemp -d /tmp/bpi-boot.XXXXXX)
	mnt_root=$(mktemp -d /tmp/bpi-root.XXXXXX)
	trap 'sudo umount "$mnt_boot" "$mnt_root" 2>/dev/null || true; rmdir "$mnt_boot" "$mnt_root" 2>/dev/null || true' EXIT

	sudo mount "$p1" "$mnt_boot"
	sudo mount "$p2" "$mnt_root"

	echo "Copying kernel FIT image & uEnv.txt to BPI-BOOT ($p1)..."
	sudo cp "$ITB_SRC" "${mnt_boot}/openwrt-bpi-r3.itb"
	sudo cp "$ITB_SRC" "${mnt_boot}/openwrt-bpi-r3.itb.bak"
	sudo cp "$UENV_TXT" "${mnt_boot}/uEnv.txt"

	echo "Extracting OpenWrt rootfs to BPI-ROOT ($p2)..."
	sudo tar --numeric-owner -xzpf "$ROOTFS_SRC" -C "$mnt_root"
	sudo mkdir -p "${mnt_root}/boot"

	sync
	echo "=== Verification ==="
	ls -lh "$mnt_boot"
	ls -la "$mnt_root/etc/chrony/chrony.conf" "$mnt_root/etc/mosquitto/mosquitto.conf" "$mnt_root/usr/local/bin/bpi-r3-bsnl-sqm.sh"
	echo "NVMe preparation complete. Safe to remove enclosure and install into BPI-R3 M.2 slot."
}

prepare_nvme_ssh() {
	local target="$1"
	find_artifacts
	[[ -f "$ITB_SRC" ]] || { echo "ERROR: OpenWrt .itb not found in ${OUT_DIR}."; exit 1; }
	[[ -f "$ROOTFS_SRC" ]] || { echo "ERROR: OpenWrt rootfs.tar.gz not found in ${OUT_DIR}."; exit 1; }
	[[ -f "$UENV_TXT" ]] || { echo "ERROR: uEnv.txt not found in ${OUT_DIR}."; exit 1; }

	echo "Checking NVMe and required tools on ${target}..."
	ssh "$target" 'set -e
		if [ ! -b /dev/nvme0n1 ]; then
			echo "ERROR: /dev/nvme0n1 not detected on BPI-R3!"
			echo "Install kmod-nvme first (apk add kmod-nvme OR opkg install kmod-nvme) and check dmesg | grep -i nvme."
			exit 1
		fi
		echo "=== Detected NVMe on BPI-R3 ==="
		if command -v lsblk >/dev/null 2>&1; then
			lsblk -o NAME,SIZE,MODEL,FSTYPE,MOUNTPOINT /dev/nvme0n1
		else
			cat /sys/block/nvme0n1/device/model 2>/dev/null || true
			ls -la /dev/nvme0n1*
		fi
		MISSING=""
		command -v parted >/dev/null 2>&1 || command -v sgdisk >/dev/null 2>&1 || MISSING="$MISSING parted"
		command -v mkfs.vfat >/dev/null 2>&1 || command -v mkfs.fat >/dev/null 2>&1 || MISSING="$MISSING dosfstools"
		command -v mkfs.ext4 >/dev/null 2>&1 || MISSING="$MISSING e2fsprogs"
		if [ -n "$MISSING" ]; then
			echo "MISSING TOOLS on BPI-R3:$MISSING"
			echo "Install them first:"
			echo "  If OpenWrt 25.x (apk):  apk update && apk add$MISSING"
			echo "  If OpenWrt 24.x (opkg): opkg update && opkg install$MISSING"
			exit 1
		fi
		echo "All required tools present."
	'

	echo ""
	echo "This will WIPE /dev/nvme0n1 on ${target} and create:"
	echo "  /dev/nvme0n1p1: 512 MiB FAT32 (label BPI-BOOT) -> openwrt-bpi-r3.itb + .bak + uEnv.txt"
	echo "  /dev/nvme0n1p2: Remaining space ext4 (label BPI-ROOT) -> OpenWrt native rootfs"
	read -r -p "Type YES to wipe and populate /dev/nvme0n1 on ${target}: " confirm
	[[ "$confirm" == "YES" ]] || { echo "Aborted."; exit 1; }

	echo "Partitioning, formatting, and mounting /dev/nvme0n1 on ${target}..."
	ssh "$target" 'set -e
		for p in /dev/nvme0n1p*; do
			[ -e "$p" ] && umount "$p" 2>/dev/null || true
		done
		if command -v wipefs >/dev/null 2>&1; then
			wipefs -a /dev/nvme0n1
		else
			dd if=/dev/zero of=/dev/nvme0n1 bs=1M count=10 conv=fsync 2>/dev/null || true
		fi
		if command -v parted >/dev/null 2>&1; then
			parted -s /dev/nvme0n1 mklabel gpt
			parted -s /dev/nvme0n1 mkpart BPI-BOOT fat32 1MiB 513MiB
			parted -s /dev/nvme0n1 set 1 esp on
			parted -s /dev/nvme0n1 mkpart BPI-ROOT ext4 513MiB 100%
		else
			sgdisk --zap-all /dev/nvme0n1
			sgdisk -n 1:2048:+512M -t 1:ef00 -c 1:BPI-BOOT /dev/nvme0n1
			sgdisk -n 2:0:0 -t 2:8300 -c 2:BPI-ROOT /dev/nvme0n1
		fi
		command -v partprobe >/dev/null 2>&1 && partprobe /dev/nvme0n1 || true
		sleep 2
		[ -b /dev/nvme0n1p1 ] && [ -b /dev/nvme0n1p2 ] || { echo "ERROR: Partition nodes /dev/nvme0n1p1..2 did not appear"; exit 1; }
		if command -v mkfs.vfat >/dev/null 2>&1; then
			mkfs.vfat -F 32 -n BPI-BOOT /dev/nvme0n1p1
		else
			mkfs.fat -F 32 -n BPI-BOOT /dev/nvme0n1p1
		fi
		mkfs.ext4 -F -L BPI-ROOT /dev/nvme0n1p2
		mkdir -p /mnt/bpi-boot /mnt/bpi-root
		mount /dev/nvme0n1p1 /mnt/bpi-boot
		mount /dev/nvme0n1p2 /mnt/bpi-root
	'

	local itb_sha
	itb_sha=$(sha256sum "$ITB_SRC" | awk '{print $1}')

	echo "Uploading kernel FIT image (53 MiB) and uEnv.txt to ${target}:/mnt/bpi-boot/ ..."
	scp -O "$ITB_SRC" "${target}:/mnt/bpi-boot/openwrt-bpi-r3.itb"
	scp -O "$UENV_TXT" "${target}:/mnt/bpi-boot/uEnv.txt"

	echo "Verifying .itb SHA-256 and creating rollback backup .itb.bak ..."
	ssh "$target" "set -e
		RSHA=\$(sha256sum /mnt/bpi-boot/openwrt-bpi-r3.itb | awk '{print \$1}')
		[ \"\$RSHA\" = \"${itb_sha}\" ] || { echo 'ERROR: SHA256 mismatch on openwrt-bpi-r3.itb!'; exit 1; }
		cp /mnt/bpi-boot/openwrt-bpi-r3.itb /mnt/bpi-boot/openwrt-bpi-r3.itb.bak
	"

	echo "Streaming rootfs.tar.gz (60 MiB) directly into ${target}:/mnt/bpi-root/ ..."
	cat "$ROOTFS_SRC" | ssh "$target" 'set -e
		tar -xzf - -C /mnt/bpi-root
		mkdir -p /mnt/bpi-root/boot
		sync
		echo "=== Verification on BPI-R3 NVMe ==="
		ls -lh /mnt/bpi-boot
		ls -la /mnt/bpi-root/etc/chrony/chrony.conf /mnt/bpi-root/etc/mosquitto/mosquitto.conf /mnt/bpi-root/usr/local/bin/bpi-r3-bsnl-sqm.sh
		umount /mnt/bpi-boot /mnt/bpi-root
		sync
		echo "NVMe populated and unmounted cleanly! Next step: --flash-emmc"
	'
}

flash_emmc() {
	local target="$1"
	[[ -f "$BL2_IMG" && -f "$FIP_BIN" ]] || { echo "ERROR: BL2/FIP binaries missing in ${OUT_DIR}."; exit 1; }

	echo "Uploading BL2 + FIP to ${target}:/tmp/ ..."
	scp -O "$BL2_IMG" "$FIP_BIN" "${target}:/tmp/"

	echo "Checking eMMC partitions on ${target}..."
	ssh "$target" 'if command -v lsblk >/dev/null 2>&1; then lsblk -o NAME,SIZE,PARTLABEL,MOUNTPOINT /dev/mmcblk0; else ls -la /dev/mmcblk0*; fi'
	echo ""
	read -r -p "Type YES to flash BL2 -> mmcblk0boot0 and FIP -> fip partition on ${target}: " confirm
	[[ "$confirm" == "YES" ]] || { echo "Aborted."; exit 1; }

	ssh "$target" 'set -e
		FIP_DEV=$(blkid -t PARTLABEL=fip -o device 2>/dev/null | grep mmcblk0 | head -n 1 || true)
		ENV_DEV=$(blkid -t PARTLABEL=ubootenv -o device 2>/dev/null | grep mmcblk0 | head -n 1 || true)
		[ -z "$FIP_DEV" ] && FIP_DEV="/dev/mmcblk0p3"
		[ -z "$ENV_DEV" ] && ENV_DEV="/dev/mmcblk0p1"
		echo "Detected FIP=$FIP_DEV ENV=$ENV_DEV"
		echo 0 > /sys/block/mmcblk0boot0/force_ro
		dd if=/tmp/bpi-r3_emmc_bl2.img of=/dev/mmcblk0boot0 conv=notrunc,fsync
		echo 1 > /sys/block/mmcblk0boot0/force_ro
		dd if=/tmp/bpi-r3_emmc_fip.bin of="$FIP_DEV" conv=notrunc,fsync
		# Wipe old U-Boot env so new NVMe default bootmenu_default=3 activates cleanly
		dd if=/dev/zero of="$ENV_DEV" bs=65536 count=8 conv=notrunc,fsync
		sync
		echo "eMMC BL2 + FIP flashed successfully! Power cycle the BPI-R3 to boot from NVMe."
	'
}

case "${1:-}" in
	--prepare-nvme)
		prepare_nvme "${2:?Specify target block device, e.g. /dev/sdb}"
		;;
	--prepare-nvme-ssh)
		prepare_nvme_ssh "${2:?Specify SSH target, e.g. root@192.168.1.1}"
		;;
	--flash-emmc)
		flash_emmc "${2:?Specify SSH target, e.g. root@192.168.1.1}"
		;;
	--status)
		find_artifacts
		echo "BL2:    $(ls -lh "$BL2_IMG" 2>/dev/null || echo MISSING)"
		echo "FIP:    $(ls -lh "$FIP_BIN" 2>/dev/null || echo MISSING)"
		echo "uEnv:   $(ls -lh "$UENV_TXT" 2>/dev/null || echo MISSING)"
		echo "ITB:    ${ITB_SRC:-BUILDING/MISSING}"
		echo "ROOTFS: ${ROOTFS_SRC:-BUILDING/MISSING}"
		;;
	*)
		echo "Usage:"
		echo "  $0 --status"
		echo "  $0 --prepare-nvme /dev/sdX                 (local USB-to-NVMe enclosure)"
		echo "  $0 --prepare-nvme-ssh root@192.168.1.1     (NVMe already inside BPI-R3)"
		echo "  $0 --flash-emmc root@192.168.1.1           (flash custom NVMe BL2+FIP to eMMC)"
		exit 1
		;;
esac
