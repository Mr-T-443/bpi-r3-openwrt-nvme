#!/usr/bin/env bash
# Automated Post-Build Verification & Security Audit for Banana Pi BPI-R3 Native NVMe Firmware
# Usage:
#   ./scripts/audit-image.sh <release_dir> [--expect-secrets | --expect-no-secrets]

set -euo pipefail

REL_DIR="${1:?Usage: $0 <release_dir> [--expect-secrets|--expect-no-secrets]}"
SECRET_MODE="${2:---expect-secrets}"

ROOTFS="${REL_DIR}/openwrt-mediatek-filogic-bananapi_bpi-r3-rootfs.tar.gz"
ITB="${REL_DIR}/openwrt-bpi-r3-nvme.itb"
FULL_CFG="${REL_DIR}/full.config"

FAIL=0
pass() { echo "  [PASS] $*"; }
fail() { echo "  [FAIL] $*" >&2; FAIL=$((FAIL + 1)); }

echo "=================================================================="
echo "  BPI-R3 Post-Build Firmware Audit: ${REL_DIR}"
echo "=================================================================="

# 1. Core artifacts present & non-empty
for f in "$ROOTFS" "$ITB" "${REL_DIR}/uEnv.txt" "${REL_DIR}/SHA256SUMS"; do
	if [[ -s "$f" ]]; then
		pass "Artifact present: $(basename "$f") ($(du -h "$f" | awk '{print $1}'))"
	else
		fail "Missing or empty artifact: $f"
	fi
done

# 2. Verify SHA256SUMS
if (cd "$REL_DIR" && sha256sum -c SHA256SUMS >/dev/null 2>&1); then
	pass "SHA256SUMS integrity verified"
else
	fail "SHA256SUMS mismatch"
fi

# 3. Verify FIT image (.itb) structure with mkimage -l
if command -v mkimage >/dev/null 2>&1; then
	ITB_INFO=$(mkimage -l "$ITB" 2>&1 || true)
	if echo "$ITB_INFO" | grep -q "config-mt7986a-bananapi-bpi-r3" && echo "$ITB_INFO" | grep -q "kernel-1"; then
		pass "FIT image structure valid (kernel-1 + DTB + overlays)"
	else
		fail "FIT image structure invalid"
	fi
fi

# 4. Inspect rootfs tarball
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
tar -tzf "$ROOTFS" > "${TMP}/files.list"

tar -xzf "$ROOTFS" -C "$TMP" \
	./lib/apk/db/installed \
	./etc/adguardhome/adguardhome.yaml \
	./etc/config/adguardhome \
	./etc/config/samba4 \
	./etc/config/aria2 \
	./etc/config/ttyd \
	./etc/ssh/sshd_config \
	./etc/uci-defaults/99-bpi-r3-nvme-opt \
	./usr/local/bin/bpi-r3-apply-baseline.sh \
	./usr/local/bin/bpi-r3-factory-reset.sh \
	./etc/openwrt_release 2>/dev/null || true

echo ""
echo "--- Release & Version Check ---"
if [[ -f "${TMP}/etc/openwrt_release" ]]; then
	grep -E 'DISTRIB_RELEASE|DISTRIB_REVISION' "${TMP}/etc/openwrt_release" | sed 's/^/  /'
	pass "OpenWrt release metadata embedded"
else
	fail "Missing /etc/openwrt_release in rootfs"
fi

echo ""
echo "--- Required Packages Check ---"
INSTALLED_PKGS=$(awk '/^P:/{p=substr($0,3)} /^V:/{v=substr($0,3); print p " " v}' "${TMP}/lib/apk/db/installed" 2>/dev/null || true)
TOTAL_PKGS=$(echo "$INSTALLED_PKGS" | grep -c . || true)
echo "  Total installed packages in rootfs: ${TOTAL_PKGS}"

for pkg in \
	adguardhome dnsmasq-full chrony-nts openssh-server openssh-sftp-server \
	samba4-server wsdd2 aria2-openssl ariang mosquitto-ssl mosquitto-client-ssl \
	wireguard-tools kmod-wireguard sqm-scripts kmod-sched-cake kmod-tcp-bbr \
	pbr etherwake luci-app-wol irqbalance nlbwmon luci-app-nlbwmon \
	vnstat2 luci-app-vnstat2 cloudflared ser2net ttyd luci-app-ttyd \
	avahi-dbus-daemon ddns-scripts-cloudflare nvme-cli smartmontools fstrim \
	gpiod-tools i2c-tools lm-sensors kmod-rtc-ds1307 kmod-pps-gpio kmod-hwmon-pwmfan \
	btop htop ncdu iperf3 bind-dig uhttpd-mod-ubus; do
	ver=$(echo "$INSTALLED_PKGS" | awk -v p="$pkg" '$1 == p {print $2; exit}')
	if [[ -n "$ver" ]]; then
		pass "Package installed: ${pkg} (${ver})"
	else
		fail "Required package MISSING: ${pkg}"
	fi
done

AGH_VER=$(echo "$INSTALLED_PKGS" | awk '$1 == "adguardhome" {print $2; exit}')
if [[ "$AGH_VER" =~ ^[1-9][0-9]*\.[0-9]+\. ]]; then
	pass "AdGuard Home version >= 1.0 (${AGH_VER})"
else
	fail "AdGuard Home version mismatch: expected >= 1.0.x, got '${AGH_VER}'"
fi

echo ""
echo "--- Excluded / Bloated Packages Check (Must Be Absent) ---"
for bad in \
	dropbear collectd luci-app-statistics rrdtool1 librrd1 \
	https-dns-proxy luci-app-https-dns-proxy \
	kmod-mt7915e kmod-mt7986-firmware kmod-mac80211 kmod-cfg80211 \
	wpad-basic-mbedtls hostapd-common wifi-scripts wireless-regdb; do
	if echo "$INSTALLED_PKGS" | awk -v p="$bad" '$1 == p {found=1} END{exit !found}'; then
		fail "Forbidden/excluded package FOUND: ${bad}"
	else
		pass "Excluded package absent: ${bad}"
	fi
done

echo ""
echo "--- Kernel Config Check (Native NVMe & Zero Power-Save) ---"
if [[ -f "$FULL_CFG" ]]; then
	if grep -q '^CONFIG_TARGET_ROOTFS_INITRAMFS=y' "$FULL_CFG"; then
		fail "CONFIG_TARGET_ROOTFS_INITRAMFS must NOT be set"
	else
		pass "Initramfs disabled (lean native NVMe boot)"
	fi
	for copt in \
		'CONFIG_TARGET_OPTIMIZATION="-O2 -pipe -mcpu=cortex-a53+crc+crypto"' \
		'CONFIG_OPENSSL_OPTIMIZE_SPEED=y' \
		'CONFIG_ZLIB_OPTIMIZE_SPEED=y' \
		'CONFIG_KERNEL_CC_OPTIMIZE_FOR_PERFORMANCE=y' \
		'CONFIG_PKG_CC_STACKPROTECTOR_STRONG=y' \
		'CONFIG_KERNEL_CC_STACKPROTECTOR_STRONG=y' \
		'CONFIG_KERNEL_STACKPROTECTOR_STRONG=y' \
		'CONFIG_PKG_FORTIFY_SOURCE_2=y' \
		'CONFIG_PKG_RELRO_FULL=y'; do
		if grep -qx "$copt" "$FULL_CFG"; then
			pass "Build flag verified: ${copt}"
		else
			fail "Build flag missing in full.config: ${copt}"
		fi
	done
fi
if [[ -f "${REL_DIR}/kernel.config" ]]; then
	for kopt in \
		"CONFIG_CC_OPTIMIZE_FOR_PERFORMANCE=y" \
		"CONFIG_INIT_STACK_ALL_ZERO=y" \
		"CONFIG_HARDENED_USERCOPY=y" \
		"CONFIG_PANIC_ON_OOPS=y" \
		"CONFIG_PANIC_TIMEOUT=5" \
		"CONFIG_NVME_CORE=y" \
		"CONFIG_BLK_DEV_NVME=y" \
		"CONFIG_NVME_HWMON=y" \
		"CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y" \
		"CONFIG_PCIEASPM_PERFORMANCE=y" \
		"CONFIG_USB_AUTOSUSPEND_DELAY=-1"; do
		if grep -qx "$kopt" "${REL_DIR}/kernel.config"; then
			pass "Kernel config verified: ${kopt}"
		else
			fail "Kernel config missing: ${kopt}"
		fi
	done
fi

echo ""
echo "--- Overlay Configs, Scripts & Permissions Check ---"
for req_file in \
	./etc/uci-defaults/99-bpi-r3-nvme-opt \
	./usr/local/bin/bpi-r3-apply-baseline.sh \
	./usr/local/bin/bpi-r3-factory-reset.sh \
	./usr/local/bin/bpi-r3-dns-check.sh \
	./usr/local/bin/bpi-r3-hwctl.sh \
	./usr/local/bin/bpi-r3-safe-reboot.sh \
	./usr/local/bin/bpi-r3-wg.sh \
	./usr/local/bin/bpi-r3-wol.sh \
	./etc/init.d/bpi-r3-perf \
	./etc/init.d/ds1307-rtc \
	./etc/sysctl.d/99-bpi-r3-opt.conf \
	./etc/adguardhome/adguardhome.yaml \
	./etc/samba/smb.conf.template \
	./etc/mosquitto/mosquitto.conf \
	./etc/chrony/chrony.conf \
	./usr/share/nftables.d/ruleset-post/90-dscp-qos.nft; do
	if grep -qx "$req_file" "${TMP}/files.list"; then
		pass "Overlay file present: ${req_file}"
	else
		fail "Overlay file MISSING: ${req_file}"
	fi
done

if grep -q 'schema_version: 35' "${TMP}/etc/adguardhome/adguardhome.yaml" && grep -q "address: '\[::\]:8080'" "${TMP}/etc/adguardhome/adguardhome.yaml"; then
	pass "adguardhome.yaml matches v1.0.1 schema 35 + [::]:8080"
else
	fail "adguardhome.yaml schema/address unexpected"
fi

echo ""
echo "--- Secrets Overlay Check (${SECRET_MODE}) ---"
if [[ "$SECRET_MODE" == "--expect-secrets" ]]; then
	for sf in \
		./root/.ssh/authorized_keys \
		./etc/ssh/ssh_host_ed25519_key \
		./etc/ssh/ssh_host_rsa_key \
		./etc/mosquitto/passwd \
		./etc/samba/smbpasswd \
		./etc/samba/secrets.tdb \
		./usr/share/bpi-r3/root.shadow.hash; do
		if grep -qx "$sf" "${TMP}/files.list"; then
			pass "Baked secret present in rootfs: ${sf}"
		else
			fail "Baked secret MISSING from rootfs: ${sf}"
		fi
	done
	AGH_USERS=$(grep -c '^  - name:' "${TMP}/etc/adguardhome/adguardhome.yaml" || true)
	if [[ "$AGH_USERS" -ge 1 ]]; then
		pass "AdGuard Home pre-authenticated users baked (${AGH_USERS} accounts)"
	else
		fail "AdGuard Home users: [] is empty in baked rootfs!"
	fi
else
	for sf in \
		./root/.ssh/authorized_keys \
		./etc/ssh/ssh_host_ed25519_key \
		./etc/ssh/ssh_host_rsa_key \
		./etc/mosquitto/passwd \
		./etc/samba/smbpasswd \
		./etc/samba/secrets.tdb \
		./usr/share/bpi-r3/root.shadow.hash; do
		if grep -qx "$sf" "${TMP}/files.list"; then
			fail "Unexpected secret present in public build: ${sf}"
		else
			pass "Secret absent (public build): ${sf}"
		fi
	done
	AGH_USERS=$(grep -c '^  - name:' "${TMP}/etc/adguardhome/adguardhome.yaml" || true)
	if [[ "$AGH_USERS" -eq 0 ]]; then
		pass "AdGuard Home users empty (public build)"
	else
		fail "Unexpected baked AdGuard Home users (${AGH_USERS}) in public build!"
	fi
fi

echo ""
echo "=================================================================="
if [[ "$FAIL" -eq 0 ]]; then
	echo "  AUDIT RESULT: ALL CHECKS PASSED (0 failures)"
	echo "=================================================================="
	exit 0
else
	echo "  AUDIT RESULT: FAILED (${FAIL} check(s) failed)"
	echo "=================================================================="
	exit 1
fi
