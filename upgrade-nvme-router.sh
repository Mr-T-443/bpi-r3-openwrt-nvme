#!/usr/bin/env bash
# Upgrade & Maintenance Script for Native-NVMe Banana Pi BPI-R3 (No USB Enclosure Needed)
# Usage:
#   ./upgrade-nvme-router.sh --backup [root@bpir3.lan]             # Pull sysupgrade /etc backup to minipc
#   ./upgrade-nvme-router.sh --kernel [root@bpir3.lan]             # Live atomic /boot/.itb + uEnv.txt update (+ .bak)
#   ./upgrade-nvme-router.sh --packages [root@bpir3.lan]           # Live native apk package upgrade
#   ./upgrade-nvme-router.sh --upgrade-nvme-ssh root@192.168.1.1   # Clean major-version rootfs refresh from SPI-NAND rescue (keeps latest backup + /srv)
#   ./upgrade-nvme-router.sh --full-offline /dev/sdX               # Clean major-version refresh via USB-NVMe enclosure

set -euo pipefail

OUT_DIR="/home/shuhaib/bpi-r3-nvme-out"
BACKUP_DIR="${OUT_DIR}/router-backups"
UENV_TXT="${OUT_DIR}/uEnv.txt"
SSH_OPTS="-o StrictHostKeyChecking=no"
mkdir -p "$BACKUP_DIR"

MODE="${1:-}"
TARGET="${2:-root@bpir3.lan}"
ITB_SRC=$(ls -1t "${OUT_DIR}/releases/latest/openwrt-bpi-r3-nvme.itb" "${OUT_DIR}/openwrt-bpi-r3-nvme.itb" "${OUT_DIR}"/openwrt-mediatek-filogic-bananapi_bpi-r3-squashfs-sysupgrade.itb 2>/dev/null | head -n 1 || true)
ROOTFS_SRC=$(ls -1t "${OUT_DIR}/releases/latest/openwrt-mediatek-filogic-bananapi_bpi-r3-rootfs.tar.gz" "${OUT_DIR}"/openwrt-mediatek-filogic-bananapi_bpi-r3-rootfs.tar.gz 2>/dev/null | head -n 1 || true)

do_backup() {
	local stamp out
	stamp=$(date +%Y%m%d-%H%M%S)
	out="${BACKUP_DIR}/bpir3-etc-backup-${stamp}.tar.gz"
	echo "Creating config backup on ${TARGET} -> ${out}..."
	ssh $SSH_OPTS "$TARGET" 'sysupgrade -b -' > "$out"
	ls -lh "$out"
	ln -sfn "$out" "${BACKUP_DIR}/latest-backup.tar.gz"
}

do_kernel_upgrade() {
	[[ -f "$ITB_SRC" ]] || { echo "ERROR: .itb not found in ${OUT_DIR}."; exit 1; }
	do_backup
	local local_sha
	local_sha=$(sha256sum "$ITB_SRC" | awk '{print $1}')
	echo "Uploading kernel FIT image (sha256=${local_sha:0:16}...) and uEnv.txt to ${TARGET}:/boot/ ..."
	ssh $SSH_OPTS "$TARGET" 'grep -q " /boot " /proc/mounts || mount -L BPI-BOOT /boot'
	scp $SSH_OPTS -O "$ITB_SRC" "${TARGET}:/boot/openwrt-bpi-r3.itb.new"
	[[ -f "$UENV_TXT" ]] && scp $SSH_OPTS -O "$UENV_TXT" "${TARGET}:/boot/uEnv.txt"
	ssh $SSH_OPTS "$TARGET" "set -e
		REMOTE_SHA=\$(sha256sum /boot/openwrt-bpi-r3.itb.new | awk '{print \$1}')
		if [ \"\$REMOTE_SHA\" != \"${local_sha}\" ]; then
			echo 'SHA256 MISMATCH! Aborting.'
			rm -f /boot/openwrt-bpi-r3.itb.new
			exit 1
		fi
		[ -f /boot/openwrt-bpi-r3.itb ] && cp -f /boot/openwrt-bpi-r3.itb /boot/openwrt-bpi-r3.itb.bak
		mv -f /boot/openwrt-bpi-r3.itb.new /boot/openwrt-bpi-r3.itb
		/usr/local/bin/bpi-r3-rtc-sync.sh 2>/dev/null || true
		sync
		ls -lh /boot/openwrt-bpi-r3.itb* /boot/uEnv.txt
		echo 'Kernel & uEnv.txt updated cleanly (rollback preserved at /boot/openwrt-bpi-r3.itb.bak).'
	"
	read -r -p "Reboot ${TARGET} now? [y/N]: " ans
	[[ "$ans" =~ ^[Yy]$ ]] && ssh $SSH_OPTS "$TARGET" 'reboot' || echo "Skipped reboot. Run 'ssh ${TARGET} reboot' when ready."
}

do_pkg_upgrade() {
	do_backup
	echo "Running live native apk upgrade on ${TARGET}..."
	ssh $SSH_OPTS "$TARGET" 'apk update && apk upgrade && sync'
}

do_upgrade_nvme_ssh() {
	local target="$1"
	local keep_cfg="${2:-keep}"
	[[ -f "$ITB_SRC" && -f "$ROOTFS_SRC" && -f "$UENV_TXT" ]] || { echo "ERROR: Missing .itb, rootfs.tar.gz, or uEnv.txt in ${OUT_DIR}."; exit 1; }
	local bkp="${BACKUP_DIR}/latest-backup.tar.gz"
	if [[ "$keep_cfg" == "keep" && ! -f "$bkp" ]]; then
		echo "ERROR: ${bkp} not found. Run '$0 --backup' first (or pass 'fresh' as 3rd arg for a clean install)."
		exit 1
	fi

	echo "Verifying ${target} is NOT currently booted from /dev/nvme0n1p2 (must run from SPI-NAND or SD rescue)..."
	ssh $SSH_OPTS "$target" 'set -e
		if grep -q "root=/dev/nvme0n1" /proc/cmdline; then
			echo "ABORT: Router is currently booted from NVMe! Flip DIP switches to SPI-NAND (A=1,B=0,C=1,D=0) to perform a spotless rootfs swap."
			exit 1
		fi
		[ -b /dev/nvme0n1p1 ] && [ -b /dev/nvme0n1p2 ] || { echo "ERROR: /dev/nvme0n1p1..2 not visible. Install kmod-nvme first."; exit 1; }
		mkdir -p /mnt/upg-boot /mnt/upg-root
		umount /mnt/upg-boot /mnt/upg-root 2>/dev/null || true
		mount /dev/nvme0n1p1 /mnt/upg-boot
		mount /dev/nvme0n1p2 /mnt/upg-root
		df -h /mnt/upg-boot /mnt/upg-root
	'

	read -r -p "Replace NVMe OS on ${target} (mode=${keep_cfg}, preserving /srv & /home)? Type YES: " confirm
	[[ "$confirm" == "YES" ]] || { echo "Aborted."; exit 1; }

	local local_sha
	local_sha=$(sha256sum "$ITB_SRC" | awk '{print $1}')
	echo "Updating /dev/nvme0n1p1 kernel (.itb + .itb.bak + uEnv.txt)..."
	ssh $SSH_OPTS "$target" '[ -f /mnt/upg-boot/openwrt-bpi-r3.itb ] && cp -f /mnt/upg-boot/openwrt-bpi-r3.itb /mnt/upg-boot/openwrt-bpi-r3.itb.bak || true'
	scp $SSH_OPTS -O "$ITB_SRC" "${target}:/mnt/upg-boot/openwrt-bpi-r3.itb"
	scp $SSH_OPTS -O "$UENV_TXT" "${target}:/mnt/upg-boot/uEnv.txt"
	ssh $SSH_OPTS "$target" "[ \"\$(sha256sum /mnt/upg-boot/openwrt-bpi-r3.itb | awk '{print \$1}')\" = \"${local_sha}\" ]"

	echo "Wiping OS directories on /dev/nvme0n1p2 (preserving /srv, /home, lost+found) and streaming new rootfs..."
	ssh $SSH_OPTS "$target" 'set -e
		find /mnt/upg-root -mindepth 1 -maxdepth 1 ! -name lost+found ! -name srv ! -name home -exec rm -rf {} +
	'
	cat "$ROOTFS_SRC" | ssh $SSH_OPTS "$target" 'set -e; if tar --version 2>/dev/null | grep -qi gnu; then tar --numeric-owner -xzpf - -C /mnt/upg-root; else tar -xzpf - -C /mnt/upg-root; fi; mkdir -p /mnt/upg-root/boot'

	if [[ "$keep_cfg" == "keep" ]]; then
		echo "Restoring backed-up /etc configs from ${bkp}..."
		cat "$bkp" | ssh $SSH_OPTS "$target" 'set -e; tar -xzf - -C /mnt/upg-root'
	fi

	ssh $SSH_OPTS "$target" 'set -e
		sync
		ls -lh /mnt/upg-boot
		umount /mnt/upg-boot /mnt/upg-root
		sync
		echo "NVMe upgrade complete! Power off, flip DIP back to eMMC (A=0,B=1,C=1,D=0), and boot."
	'
}

do_full_offline() {
	local dev="$1"
	[[ -b "$dev" ]] || { echo "ERROR: $dev is not a block device."; exit 1; }
	[[ -f "$ITB_SRC" && -f "$ROOTFS_SRC" ]] || { echo "ERROR: Missing .itb or rootfs.tar.gz in ${OUT_DIR}."; exit 1; }
	local bkp="${BACKUP_DIR}/latest-backup.tar.gz"
	[[ -f "$bkp" ]] || { echo "ERROR: Run --backup first so ${bkp} exists!"; exit 1; }

	local p1 p2 mnt_boot mnt_root
	if [[ "$dev" =~ [0-9]$ ]]; then p1="${dev}p1"; p2="${dev}p2"; else p1="${dev}1"; p2="${dev}2"; fi

	read -r -p "Refresh rootfs on ${p2} (restoring ${bkp}) and kernel on ${p1}? Type YES: " confirm
	[[ "$confirm" == "YES" ]] || { echo "Aborted."; exit 1; }

	mnt_boot=$(mktemp -d /tmp/bpi-upg-boot.XXXXXX)
	mnt_root=$(mktemp -d /tmp/bpi-upg-root.XXXXXX)
	trap 'sudo umount "$mnt_boot" "$mnt_root" 2>/dev/null || true; rmdir "$mnt_boot" "$mnt_root" 2>/dev/null || true' EXIT

	sudo mount "$p1" "$mnt_boot"
	sudo mount "$p2" "$mnt_root"

	[ -f "${mnt_boot}/openwrt-bpi-r3.itb" ] && sudo cp -f "${mnt_boot}/openwrt-bpi-r3.itb" "${mnt_boot}/openwrt-bpi-r3.itb.bak"
	sudo cp -f "$ITB_SRC" "${mnt_boot}/openwrt-bpi-r3.itb"
	[[ -f "$UENV_TXT" ]] && sudo cp -f "$UENV_TXT" "${mnt_boot}/uEnv.txt"

	echo "Refreshing rootfs (keeping /srv and /home untouched if present)..."
	sudo find "$mnt_root" -mindepth 1 -maxdepth 1 ! -name 'lost+found' ! -name 'srv' ! -name 'home' -exec rm -rf {} +
	sudo tar --numeric-owner -xzpf "$ROOTFS_SRC" -C "$mnt_root"
	sudo mkdir -p "${mnt_root}/boot"
	echo "Restoring backed-up /etc configs from ${bkp}..."
	sudo tar --numeric-owner -xzpf "$bkp" -C "$mnt_root"
	sync
	echo "Full offline NVMe upgrade complete (configs + /srv preserved)."
}

case "$MODE" in
	--backup)           do_backup ;;
	--kernel)           do_kernel_upgrade ;;
	--packages)         do_pkg_upgrade ;;
	--upgrade-nvme-ssh) do_upgrade_nvme_ssh "${2:?Specify rescue SSH target, e.g. root@192.168.1.1}" "${3:-keep}" ;;
	--full-offline)     do_full_offline "${2:?Specify NVMe block device, e.g. /dev/sdb}" ;;
	*)
		echo "Usage:"
		echo "  $0 --backup [root@bpir3.lan]"
		echo "  $0 --kernel [root@bpir3.lan]"
		echo "  $0 --packages [root@bpir3.lan]"
		echo "  $0 --upgrade-nvme-ssh root@192.168.1.1 [keep|fresh]"
		echo "  $0 --full-offline /dev/sdX"
		exit 1
		;;
esac
