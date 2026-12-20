#!/usr/bin/env bash
# Automated Post-Build Verification, Size Gate & Security Audit for Banana Pi BPI-R3 Native NVMe Firmware
# Usage:
#   ./scripts/audit-image.sh <release_dir> [--expect-secrets | --expect-no-secrets]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PKG_JSON="${REPO_DIR}/config/packages.json"

REL_DIR="${1:?Usage: $0 <release_dir> [--expect-secrets|--expect-no-secrets]}"
SECRET_MODE="${2:---expect-no-secrets}"
FWTOOL_BIN="${FWTOOL_BIN:-}"

ROOTFS="${REL_DIR}/openwrt-mediatek-filogic-bananapi_bpi-r3-rootfs.tar.gz"
ITB="${REL_DIR}/openwrt-bpi-r3-nvme.itb"
SQUASHFS_ITB="${REL_DIR}/openwrt-mediatek-filogic-bananapi_bpi-r3-squashfs-sysupgrade.itb"
SDCARD_IMG="${REL_DIR}/openwrt-mediatek-filogic-bananapi_bpi-r3-sdcard.img.gz"
NVME_SYSUPG=$(ls -1 "${REL_DIR}"/openwrt-*-bananapi_bpi-r3-nvme-sysupgrade.tar 2>/dev/null | head -n 1 || true)
FULL_CFG="${REL_DIR}/full.config"
MANIFEST="${REL_DIR}/packages.manifest"

FAIL=0
pass() { echo "  [PASS] $*"; }
fail() { echo "  [FAIL] $*" >&2; FAIL=$((FAIL + 1)); }

check_size_bounds() {
	local file="$1" min_mb="$2" max_mb="$3"
	if [[ ! -s "$file" ]]; then
		fail "Missing or empty artifact: $(basename "$file")"
		return
	fi
	local bytes mb
	bytes=$(stat -c%s "$file")
	mb=$(( bytes / 1048576 ))
	if (( bytes < min_mb * 1048576 || bytes > max_mb * 1048576 )); then
		fail "Image size out of bounds for $(basename "$file"): ${mb} MiB (expected ${min_mb}–${max_mb} MiB)"
	else
		pass "Artifact size OK: $(basename "$file") ($(du -h "$file" | awk '{print $1}'), bounds ${min_mb}–${max_mb} MiB)"
	fi
}

echo "=================================================================="
echo "  BPI-R3 Post-Build Firmware Audit: ${REL_DIR}"
echo "=================================================================="

# 1. Core artifacts present & within expected size bounds
check_size_bounds "$ITB" 2 24
check_size_bounds "$ROOTFS" 5 128
check_size_bounds "$SQUASHFS_ITB" 8 128
check_size_bounds "$SDCARD_IMG" 10 192
if [[ -n "$NVME_SYSUPG" ]]; then
	check_size_bounds "$NVME_SYSUPG" 8 160
else
	fail "Missing NVMe sysupgrade bundle: openwrt-*-bananapi_bpi-r3-nvme-sysupgrade.tar"
fi

for f in "${REL_DIR}/uEnv.txt" "${REL_DIR}/SHA256SUMS" "$MANIFEST" "${REL_DIR}/build-provenance.txt"; do
	if [[ -s "$f" ]]; then
		pass "Metadata artifact present: $(basename "$f") ($(du -h "$f" | awk '{print $1}'))"
	else
		fail "Missing or empty metadata artifact: $(basename "$f")"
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

# 4. Verify Native NVMe sysupgrade bundle (.tar + fwtool metadata + internal SHA256SUMS)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo ""
echo "--- NVMe Sysupgrade Bundle Integrity Check ---"
if [[ -n "$NVME_SYSUPG" && -s "$NVME_SYSUPG" ]]; then
	mkdir -p "${TMP}/nvme-check"
	if [[ -n "$FWTOOL_BIN" && -x "$FWTOOL_BIN" ]]; then
		if "$FWTOOL_BIN" -i "${TMP}/sysupgrade.meta" "$NVME_SYSUPG" && grep -q 'bananapi,bpi-r3' "${TMP}/sysupgrade.meta"; then
			pass "NVMe sysupgrade bundle carries valid OpenWrt fwtool device metadata (bananapi,bpi-r3)"
		else
			fail "NVMe sysupgrade bundle missing or invalid fwtool metadata"
		fi
		"$FWTOOL_BIN" -q -i /dev/null -T "$NVME_SYSUPG" | tar -xf - -C "${TMP}/nvme-check"
	else
		tar -xf "$NVME_SYSUPG" -C "${TMP}/nvme-check"
	fi

	for req in openwrt-bpi-r3-nvme.itb rootfs.tar.gz uEnv.txt SHA256SUMS; do
		if [[ -s "${TMP}/nvme-check/nvme-sysupgrade/${req}" ]]; then
			pass "NVMe sysupgrade member present: nvme-sysupgrade/${req}"
		else
			fail "NVMe sysupgrade member missing: nvme-sysupgrade/${req}"
		fi
	done

	if (cd "${TMP}/nvme-check/nvme-sysupgrade" && sha256sum -c SHA256SUMS >/dev/null 2>&1); then
		pass "NVMe sysupgrade internal SHA256SUMS verified"
	else
		fail "NVMe sysupgrade internal SHA256SUMS mismatch"
	fi
fi

# 5. Inspect rootfs tarball
tar -tzf "$ROOTFS" > "${TMP}/files.list"
tar -xzf "$ROOTFS" -C "$TMP" \
	./lib/apk/db/installed \
	./etc/openwrt_release \
	./etc/config/https-dns-proxy \
	./etc/config/samba4 \
	./etc/samba/smb.conf.template \
	./etc/avahi/avahi-daemon.conf \
	./etc/ssh/sshd_config \
	./etc/uci-defaults/99-bpi-r3-nvme-opt \
	./etc/init.d/bpi-r3-chrony-nts \
	./etc/init.d/bpi-r3-rtc-pps \
	./etc/init.d/bpi-r3-dnssec-time \
	./etc/init.d/nlbwmon-save \
	./etc/config/nlbwmon \
	./etc/hotplug.d/iface/95-voip-bsnl \
	./etc/hotplug.d/iface/99-duckdns \
	./etc/hotplug.d/ntp/90-bpi-r3-dnssec-time \
	./etc/asterisk/pjsip.conf \
	./lib/upgrade/zz-nvme-bpi-r3.sh \
	./usr/local/bin/bpi-r3-apply-baseline.sh \
	./usr/local/bin/bpi-r3-dns-check.sh \
	./usr/local/bin/bpi-r3-factory-reset.sh \
	./usr/local/bin/bpi-r3-failover.sh \
	./usr/local/bin/bpi-r3-install-extras.sh \
	./usr/local/bin/bpi-r3-pppoe-redial.sh \
	./usr/local/bin/bpi-r3-rtc-sync.sh \
	./usr/local/bin/bpi-r3-safe-reboot.sh \
	./usr/local/bin/bpi-r3-upgrade.sh \
	./usr/local/bin/bpi-r3-wg-setup.sh 2>/dev/null || true

echo ""
echo "--- Release & Version Check ---"
if [[ -f "${TMP}/etc/openwrt_release" ]]; then
	grep -E 'DISTRIB_RELEASE|DISTRIB_REVISION' "${TMP}/etc/openwrt_release" | sed 's/^/  /'
	pass "OpenWrt release metadata embedded"
else
	fail "Missing /etc/openwrt_release in rootfs"
fi

echo ""
echo "--- Package Selection & Exclusion Check (against config/packages.json) ---"
if python3 - "$PKG_JSON" "${TMP}/lib/apk/db/installed" << 'PY_PKG'
import json, sys

spec = json.load(open(sys.argv[1], encoding='utf-8'))
installed_names = set()
provided_names = set()
versions = {}

cur_pkg = None
for raw in open(sys.argv[2], encoding='utf-8'):
    line = raw.rstrip('\n')
    if line.startswith('P:'):
        cur_pkg = line[2:]
        installed_names.add(cur_pkg)
        provided_names.add(cur_pkg)
    elif line.startswith('V:') and cur_pkg:
        versions[cur_pkg] = line[2:]
    elif line.startswith('p:'):
        for tok in line[2:].split():
            base = tok.split('=', 1)[0]
            if base:
                provided_names.add(base)

selected = sorted(set(spec['packages']['retained_default'] + spec['packages']['added'] + spec['packages'].get('custom_added', [])))
excluded = sorted(set(spec['packages']['excluded']))

print(f"  Total installed apk packages in rootfs: {len(installed_names)}")
missing = [p for p in selected if p not in provided_names]
present_excluded = [p for p in excluded if p in installed_names]

if missing:
    for p in missing:
        print(f"  [FAIL] Required package MISSING: {p}", file=sys.stderr)
else:
    print(f"  [PASS] All {len(selected)} selected packages from config/packages.json verified installed/provided")

if present_excluded:
    for p in present_excluded:
        print(f"  [FAIL] Excluded package FOUND: {p}", file=sys.stderr)
else:
    print(f"  [PASS] All {len(excluded)} excluded packages from config/packages.json confirmed absent")

sys.exit(1 if (missing or present_excluded) else 0)
PY_PKG
then
	:
else
	FAIL=$((FAIL + 1))
fi

echo ""
echo "--- Kernel Config Check (Native NVMe, ext4 & Performance/Hardening) ---"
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
	if grep -qx 'CONFIG_PACKAGE_dnsmasq_full_broken_rtc=y' "$FULL_CFG"; then
		fail "CONFIG_PACKAGE_dnsmasq_full_broken_rtc must NOT be set (DS3231 RTC provides real epoch timestamps)"
	else
		pass "dnsmasq-full RTC mode enabled (broken_rtc disabled)"
	fi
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
			"CONFIG_EXT4_FS=y" \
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
	echo "--- Kernel Patch Verification (sfp.ko HSGQ/ODI XPON RX_LOS quirk) ---"
	SFP_KO_ENTRY=$(grep -E '^\./lib/modules/[^/]+/sfp\.ko$' "${TMP}/files.list" | head -n 1 || true)
	if [[ -n "$SFP_KO_ENTRY" ]]; then
		tar -xzf "$ROOTFS" -C "$TMP" "$SFP_KO_ENTRY"
		SFP_KO_PATH="${TMP}/${SFP_KO_ENTRY#./}"
		if python3 - "$SFP_KO_PATH" << 'PY_SFP'
import subprocess, sys

ko = sys.argv[1]
blob = open(ko, "rb").read()

# Locate string sections in ELF64
secs = {}
sec_out = subprocess.check_output(["readelf", "-S", "-W", ko], text=True)
for ln in sec_out.splitlines():
    ln = ln.strip()
    if not ln.startswith("["):
        continue
    idx_end = ln.find("]")
    parts = ln[idx_end + 1:].split()
    if len(parts) >= 5 and parts[1] == "PROGBITS":
        secs[parts[0]] = (int(parts[3], 16), int(parts[4], 16))

def read_cstr(sec_name, addend):
    off, _ = secs[sec_name]
    p = off + addend
    end = blob.index(b"\0", p)
    return blob[p:end].decode("utf-8", "replace")

rela_out = subprocess.check_output(["readelf", "-r", "-W", ko], text=True)
relocs = {}
in_rodata = False
for ln in rela_out.splitlines():
    if ln.startswith("Relocation section"):
        in_rodata = (".rela.rodata'" in ln)
        continue
    if not in_rodata or not ln.strip() or ln.strip().startswith("Offset"):
        continue
    parts = ln.split()
    off = int(parts[0], 16)
    sym = parts[4]
    add = int(parts[6], 16) if len(parts) > 6 else 0
    relocs[off] = (sym, add)

quirks = {}
for off, (sym, add) in sorted(relocs.items()):
    if sym not in secs or not sym.startswith(".rodata.str"):
        continue
    part_rel = relocs.get(off + 8)
    if not part_rel or part_rel[0] not in secs or not part_rel[0].startswith(".rodata.str"):
        continue
    vendor = read_cstr(sym, add)
    part = read_cstr(part_rel[0], part_rel[1])
    if (vendor, part) in {("HUAWEI", "MA5671A"), ("HSGQ", "HSGQ-XPON-Stick"), ("ODI", "DFP-34X-2C2")}:
        quirks[(vendor, part)] = (relocs.get(off + 16), relocs.get(off + 24))

ref = quirks.get(("HUAWEI", "MA5671A"))
if not ref or not ref[0] or not ref[1]:
    print("  [FAIL] Could not locate reference HUAWEI/MA5671A quirk in sfp.ko", file=sys.stderr)
    sys.exit(1)

ok = True
for key in (("HSGQ", "HSGQ-XPON-Stick"), ("ODI", "DFP-34X-2C2")):
    got = quirks.get(key)
    if got != ref:
        print(f"  [FAIL] sfp.ko quirk mismatch for {key[0]}/{key[1]}: got={got} expected={ref}", file=sys.stderr)
        ok = False
    else:
        print(f"  [PASS] sfp.ko quirk verified: {key[0]}/{key[1]} -> 2500base-X + ignore_tx_fault_and_los")

sys.exit(0 if ok else 1)
PY_SFP
		then
			:
		else
			FAIL=$((FAIL + 1))
		fi
	else
		fail "sfp.ko missing from rootfs (/lib/modules/*/sfp.ko)"
	fi

echo ""
echo "--- Overlay Configs, Scripts & Shell Syntax Check ---"
for req_file in \
	./etc/uci-defaults/99-bpi-r3-nvme-opt \
	./lib/upgrade/zz-nvme-bpi-r3.sh \
	./usr/local/bin/bpi-r3-apply-baseline.sh \
	./usr/local/bin/bpi-r3-factory-reset.sh \
	./usr/local/bin/bpi-r3-failover.sh \
	./usr/local/bin/bpi-r3-install-extras.sh \
	./usr/local/bin/bpi-r3-dns-check.sh \
	./usr/local/bin/bpi-r3-pppoe-redial.sh \
	./usr/local/bin/bpi-r3-rtc-sync.sh \
	./usr/local/bin/bpi-r3-safe-reboot.sh \
	./usr/local/bin/bpi-r3-upgrade.sh \
	./usr/local/bin/bpi-r3-wg-setup.sh \
	./etc/init.d/bpi-r3-perf \
	./etc/init.d/bpi-r3-chrony-nts \
	./etc/init.d/bpi-r3-rtc-pps \
	./etc/init.d/bpi-r3-dnssec-time \
	./etc/init.d/nlbwmon-save \
	./etc/config/nlbwmon \
	./etc/init.d/onud \
	./usr/sbin/onud \
	./etc/config/onu \
	./usr/share/rpcd/ucode/luci.onu \
	./www/luci-static/resources/view/status/onu/dashboard.js \
	./www/luci-static/resources/view/status/onu/onu.css \
	./www/luci-static/resources/view/status/include/25_onu.js \
	./etc/init.d/rtcd \
	./usr/sbin/rtcd \
	./etc/config/rtc \
	./usr/share/rpcd/ucode/luci.rtc \
	./www/luci-static/resources/view/status/rtc/dashboard.js \
	./www/luci-static/resources/view/status/rtc/chrony.js \
	./www/luci-static/resources/view/status/rtc/rtc.css \
	./www/luci-static/resources/view/status/include/26_rtc.js \
	./etc/hotplug.d/iface/95-voip-bsnl \
	./etc/hotplug.d/iface/99-duckdns \
	./etc/hotplug.d/ntp/90-bpi-r3-dnssec-time \
	./etc/config/siproxd \
	./etc/asterisk/rtp.conf \
	./etc/mosquitto/mosquitto.conf \
	./etc/config/mosquitto \
	./etc/avahi/services/mqtt.service \
	./etc/sysctl.d/99-bpi-r3-opt.conf \
	./etc/config/https-dns-proxy \
	./etc/config/samba4 \
	./etc/samba/smb.conf.template \
	./etc/avahi/avahi-daemon.conf \
	./etc/chrony/chrony.conf \
	./etc/sysupgrade.conf; do
	if grep -qx "$req_file" "${TMP}/files.list"; then
		pass "Overlay file present: ${req_file}"
	else
		fail "Overlay file MISSING: ${req_file}"
	fi
done

for sh_file in \
	"${TMP}/etc/uci-defaults/99-bpi-r3-nvme-opt" \
	"${TMP}/etc/init.d/bpi-r3-chrony-nts" \
	"${TMP}/etc/init.d/bpi-r3-rtc-pps" \
	"${TMP}/etc/init.d/bpi-r3-dnssec-time" \
	"${TMP}/etc/init.d/nlbwmon-save" \
	"${TMP}/etc/hotplug.d/iface/95-voip-bsnl" \
	"${TMP}/etc/hotplug.d/iface/99-duckdns" \
	"${TMP}/etc/hotplug.d/ntp/90-bpi-r3-dnssec-time" \
	"${TMP}/lib/upgrade/zz-nvme-bpi-r3.sh" \
	"${TMP}/usr/local/bin/bpi-r3-apply-baseline.sh" \
	"${TMP}/usr/local/bin/bpi-r3-dns-check.sh" \
	"${TMP}/usr/local/bin/bpi-r3-factory-reset.sh" \
	"${TMP}/usr/local/bin/bpi-r3-failover.sh" \
	"${TMP}/usr/local/bin/bpi-r3-install-extras.sh" \
	"${TMP}/usr/local/bin/bpi-r3-pppoe-redial.sh" \
	"${TMP}/usr/local/bin/bpi-r3-rtc-sync.sh" \
	"${TMP}/usr/local/bin/bpi-r3-safe-reboot.sh" \
	"${TMP}/usr/local/bin/bpi-r3-upgrade.sh" \
	"${TMP}/usr/local/bin/bpi-r3-wg-setup.sh"; do
	if [[ -f "$sh_file" ]] && sh -n "$sh_file"; then
		pass "POSIX sh syntax OK: $(basename "$sh_file")"
	else
		fail "POSIX sh syntax FAILED: $(basename "$sh_file")"
	fi
done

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
	if [[ -f "${TMP}/etc/asterisk/pjsip.conf" ]] && grep -qE '^[[:space:]]*password[[:space:]]*=' "${TMP}/etc/asterisk/pjsip.conf"; then
		fail "Active SIP password found in /etc/asterisk/pjsip.conf in public build"
	else
		pass "No active SIP credentials in /etc/asterisk/pjsip.conf (public build)"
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
