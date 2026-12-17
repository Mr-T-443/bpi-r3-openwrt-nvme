# Native NVMe sysupgrade support for Banana Pi BPI-R3 (LuCI Web UI + CLI sysupgrade)
# Sourced automatically by /lib/functions.sh (include /lib/upgrade) AFTER platform.sh.
# Active ONLY when booted natively from /dev/nvme0n1 (no-op on SPI-NAND/SD/eMMC rescue).

nvme_bpi_r3_active() {
	[ "$(board_name)" = "bananapi,bpi-r3" ] || return 1
	grep -q 'root=/dev/nvme0n1' /proc/cmdline 2>/dev/null
}

if nvme_bpi_r3_active; then
	RAMFS_COPY_BIN="${RAMFS_COPY_BIN} /usr/bin/sha256sum /usr/sbin/blkid /bin/tar /usr/bin/tar"

	nvme_extract_stream() {
		local img="$1"
		if fwtool -q -i /dev/null "$img" 2>/dev/null; then
			fwtool -q -T -i /dev/null "$img"
		else
			cat "$img"
		fi
	}

	platform_pre_upgrade() {
		v "NVMe pre-upgrade: flushing buffers and unmounting /boot..."
		sync
		umount /boot 2>/dev/null || true
	}

	platform_check_image() {
		local img="$1"
		[ "$#" -gt 1 ] && return 1

		if [ ! -b /dev/nvme0n1p1 ] || [ ! -b /dev/nvme0n1p2 ]; then
			echo "NVMe partitions /dev/nvme0n1p1 and /dev/nvme0n1p2 not found."
			return 1
		fi

		local list
		list="$(nvme_extract_stream "$img" | tar -tf - 2>/dev/null || true)"
		if [ -z "$list" ]; then
			echo "Invalid NVMe sysupgrade archive. Upload openwrt-*-bananapi_bpi-r3-nvme-sysupgrade.tar (not squashfs-sysupgrade.itb)."
			return 1
		fi

		local req
		for req in \
			nvme-sysupgrade/openwrt-bpi-r3-nvme.itb \
			nvme-sysupgrade/rootfs.tar.gz \
			nvme-sysupgrade/uEnv.txt \
			nvme-sysupgrade/SHA256SUMS; do
			if ! printf '%s\n' "$list" | grep -qx "$req"; then
				echo "NVMe sysupgrade bundle is missing required member: $req"
				return 1
			fi
		done

		return 0
	}

	platform_do_upgrade() {
		local img="$1"
		local stage="/tmp/nvme-stage"
		local mnt_boot="/tmp/nvme-boot"
		local mnt_root="/tmp/nvme-root"

		v "NVMe sysupgrade: staging and verifying firmware bundle in RAM..."
		rm -rf "$stage" "$mnt_boot" "$mnt_root"
		mkdir -p "$stage" "$mnt_boot" "$mnt_root"

		if ! nvme_extract_stream "$img" | tar -xf - -C "$stage"; then
			v "ERROR: Failed to extract NVMe sysupgrade bundle — NVMe untouched."
			return 1
		fi

		if [ ! -f "${stage}/nvme-sysupgrade/SHA256SUMS" ]; then
			v "ERROR: Missing internal SHA256SUMS — NVMe untouched."
			return 1
		fi

		if ! (cd "${stage}/nvme-sysupgrade" && sha256sum -c SHA256SUMS); then
			v "ERROR: Internal SHA-256 verification failed — aborting before touching NVMe."
			return 1
		fi

		# Ensure target NVMe partitions are not mounted anywhere stale
		umount /dev/nvme0n1p1 2>/dev/null || true
		umount /dev/nvme0n1p2 2>/dev/null || true

		mount /dev/nvme0n1p1 "$mnt_boot" || {
			v "ERROR: Failed to mount /dev/nvme0n1p1 (BPI-BOOT)"
			return 1
		}
		mount /dev/nvme0n1p2 "$mnt_root" || {
			v "ERROR: Failed to mount /dev/nvme0n1p2 (BPI-ROOT)"
			umount "$mnt_boot" 2>/dev/null || true
			return 1
		}

		v "NVMe sysupgrade: updating /boot kernel FIT image (preserving .itb.bak rollback)..."
		[ -f "${mnt_boot}/openwrt-bpi-r3.itb" ] && cp -f "${mnt_boot}/openwrt-bpi-r3.itb" "${mnt_boot}/openwrt-bpi-r3.itb.bak"
		[ -f "${mnt_boot}/uEnv.txt" ] && cp -f "${mnt_boot}/uEnv.txt" "${mnt_boot}/uEnv.txt.bak"

		cp -f "${stage}/nvme-sysupgrade/openwrt-bpi-r3-nvme.itb" "${mnt_boot}/openwrt-bpi-r3.itb.new"
		local exp_sha got_sha
		exp_sha="$(awk '/openwrt-bpi-r3-nvme\.itb$/{print $1; exit}' "${stage}/nvme-sysupgrade/SHA256SUMS")"
		got_sha="$(sha256sum "${mnt_boot}/openwrt-bpi-r3.itb.new" | awk '{print $1}')"
		if [ "$exp_sha" != "$got_sha" ]; then
			v "ERROR: Kernel FIT SHA-256 mismatch on BPI-BOOT! Keeping previous kernel."
			rm -f "${mnt_boot}/openwrt-bpi-r3.itb.new"
			umount "$mnt_root" "$mnt_boot" 2>/dev/null || true
			return 1
		fi
		mv -f "${mnt_boot}/openwrt-bpi-r3.itb.new" "${mnt_boot}/openwrt-bpi-r3.itb"
		cp -f "${stage}/nvme-sysupgrade/uEnv.txt" "${mnt_boot}/uEnv.txt"
		sync
		umount "$mnt_boot"

		v "NVMe sysupgrade: replacing OS rootfs on BPI-ROOT (preserving /srv, /home, /data)..."
		find "$mnt_root" -mindepth 1 -maxdepth 1 \
			! -name 'lost+found' ! -name 'srv' ! -name 'home' ! -name 'data' \
			-exec rm -rf {} +

		if tar --version 2>/dev/null | grep -qi 'gnu'; then
			tar --numeric-owner -xzpf "${stage}/nvme-sysupgrade/rootfs.tar.gz" -C "$mnt_root"
		else
			tar -xzpf "${stage}/nvme-sysupgrade/rootfs.tar.gz" -C "$mnt_root"
		fi
		mkdir -p "${mnt_root}/boot" "${mnt_root}/srv/share"

		# Keep current wall clock monotonic via sysfixtime across reboot
		touch "${mnt_root}/etc/sysfixtime.stamp"
		sync

		# Leave $mnt_root mounted only if platform_copy_config will run next; otherwise unmount cleanly
		if [ -z "$UPGRADE_BACKUP" ]; then
			umount "$mnt_root" 2>/dev/null || true
			rm -rf "$stage"
		fi
	}

	platform_copy_config() {
		local mnt_root="/tmp/nvme-root"
		if [ -n "$UPGRADE_BACKUP" ] && [ -f "$UPGRADE_BACKUP" ]; then
			v "NVMe sysupgrade: restoring preserved configuration backup..."
			mkdir -p "$mnt_root"
			if ! grep -q " ${mnt_root} " /proc/mounts 2>/dev/null; then
				mount /dev/nvme0n1p2 "$mnt_root" || return 1
			fi
			if tar --version 2>/dev/null | grep -qi 'gnu'; then
				tar --numeric-owner -xzpf "$UPGRADE_BACKUP" -C "$mnt_root"
			else
				tar -xzpf "$UPGRADE_BACKUP" -C "$mnt_root"
			fi
			# Signal uci-defaults not to overwrite user-customized UCI configs on boot
			touch "${mnt_root}/etc/.bpi-r3-upgraded"
			touch "${mnt_root}/etc/sysfixtime.stamp"
			sync
			umount "$mnt_root" 2>/dev/null || true
		fi
		rm -rf /tmp/nvme-stage
	}
fi
