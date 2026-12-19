#!/usr/bin/env bash
# ==============================================================================
# Banana Pi BPI-R3 (MT7986A) — Three-Layer Reproducible OpenWrt Firmware Builder
# ==============================================================================
# Layer 1: Disposable upstream OpenWrt git worktree or shallow tag clone (e.g. v25.12.6)
# Layer 2: Public Git blueprint (config/packages.json, config/diffconfig-*, kernel-nvme-perf.fragment, configs/)
# Layer 3: Private local secrets overlay (~/.bpi-r3-secrets, NEVER committed to Git)
#
# Usage:
#   ./scripts/build-firmware.sh                        # Fresh clean build of latest configured tag with secrets
#   ./scripts/build-firmware.sh --tag v25.12.7         # Build a specific stable OpenWrt tag
#   ./scripts/build-firmware.sh --clean-worktree       # Wipe & recreate fresh worktree from scratch
#   ./scripts/build-firmware.sh --no-secrets           # Build public/sanitized image (no credentials)
#   ./scripts/build-firmware.sh --ci --tag v25.12.6    # GitHub Actions CI mode (shallow clone, public, no repo writes)
#   ./scripts/build-firmware.sh --feed-branch pinned   # Use exact feeds.conf.default commits
#   ./scripts/build-firmware.sh --jobs 4               # Override parallel compile jobs

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

OPENWRT_MIRROR="${OPENWRT_MIRROR:-${HOME}/openwrt}"
OPENWRT_URL="${OPENWRT_URL:-https://git.openwrt.org/openwrt/openwrt.git}"
OPENWRT_FALLBACK_URL="https://github.com/openwrt/openwrt.git"
LUCI_ONU_URL="${LUCI_ONU_URL:-https://github.com/Mr-T-443/luci-app-onu.git}"
LUCI_ONU_REF="${LUCI_ONU_REF:-main}"
LUCI_ONU_COMMIT="unknown"
LUCI_RTC_URL="${LUCI_RTC_URL:-https://github.com/Mr-T-443/luci-app-rtc.git}"
LUCI_RTC_REF="${LUCI_RTC_REF:-main}"
LUCI_RTC_COMMIT="unknown"
TAG="v25.12.6"
FEED_BRANCH="auto"
WORKTREE=""
DL_DIR="${DL_DIR:-}"
CCACHE_DIR="${CCACHE_DIR:-}"
OUTPUT_DIR=""
SECRETS_DIR="${HOME}/.bpi-r3-secrets"
USE_SECRETS=1
CLEAN_WORKTREE=0
SHALLOW_CLONE=0
UPDATE_REPO_CONFIG=1
JOBS="$(( $(nproc) + 1 ))"

while [[ $# -gt 0 ]]; do
	case "$1" in
		--tag)                    TAG="$2"; shift 2 ;;
		--feed-branch)            FEED_BRANCH="$2"; shift 2 ;;
		--mirror)                 OPENWRT_MIRROR="$2"; shift 2 ;;
		--openwrt-url)            OPENWRT_URL="$2"; shift 2 ;;
		--luci-onu-url)           LUCI_ONU_URL="$2"; shift 2 ;;
		--luci-onu-ref)           LUCI_ONU_REF="$2"; shift 2 ;;
		--luci-rtc-url)           LUCI_RTC_URL="$2"; shift 2 ;;
		--luci-rtc-ref)           LUCI_RTC_REF="$2"; shift 2 ;;
		--worktree)               WORKTREE="$2"; shift 2 ;;
		--dl-dir)                 DL_DIR="$2"; shift 2 ;;
		--ccache-dir)             CCACHE_DIR="$2"; shift 2 ;;
		--output-dir)             OUTPUT_DIR="$2"; shift 2 ;;
		--secrets-dir)            SECRETS_DIR="$2"; shift 2 ;;
		--no-secrets)             USE_SECRETS=0; shift ;;
		--clean-worktree)         CLEAN_WORKTREE=1; shift ;;
		--shallow-clone)          SHALLOW_CLONE=1; shift ;;
		--no-repo-config-update)  UPDATE_REPO_CONFIG=0; shift ;;
		--ci)
			USE_SECRETS=0
			SHALLOW_CLONE=1
			CLEAN_WORKTREE=1
			UPDATE_REPO_CONFIG=0
			shift
			;;
		--jobs)                   JOBS="$2"; shift 2 ;;
		-h|--help)
			sed -n '2,20p' "$0"
			exit 0
			;;
		*)
			echo "ERROR: Unknown option: $1" >&2
			exit 1
			;;
	esac
done

VER="${TAG#v}"
[[ -n "$WORKTREE" ]]   || WORKTREE="${HOME}/openwrt-build-${TAG}"
[[ -n "$DL_DIR" ]]     || DL_DIR="${OPENWRT_MIRROR}/dl"
[[ -n "$CCACHE_DIR" ]] || CCACHE_DIR="${OPENWRT_MIRROR}/.ccache"

# Ensure PATH contains no spaces (OpenWrt buildsystem prerequisite)
if [[ "$PATH" == *" "* ]]; then
	export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
fi

if [[ "$FEED_BRANCH" == "auto" ]]; then
	if [[ "$TAG" =~ ^v([0-9]+\.[0-9]+)\..*$ ]]; then
		FEED_BRANCH="openwrt-${BASH_REMATCH[1]}"
	else
		FEED_BRANCH="pinned"
	fi
fi

STAMP="$(date +%Y%m%d-%H%M%S)"
if [[ -n "$OUTPUT_DIR" ]]; then
	REL_DIR="$OUTPUT_DIR"
else
	REL_DIR="${REPO_DIR}/releases/${TAG}-${STAMP}"
fi

PKG_JSON="${REPO_DIR}/config/packages.json"
SEED_CFG="${REPO_DIR}/config/diffconfig-${VER}"
if [[ ! -f "$SEED_CFG" ]]; then
	SEED_CFG=$(ls -1 "${REPO_DIR}"/config/diffconfig-* 2>/dev/null | sort -V | tail -n 1 || true)
fi
if [[ -z "$SEED_CFG" || ! -f "$SEED_CFG" ]]; then
	echo "ERROR: No seed diffconfig found under ${REPO_DIR}/config/diffconfig-*" >&2
	exit 1
fi
KFRAG="${REPO_DIR}/config/kernel-nvme-perf.fragment"

echo "=================================================================="
echo "  Banana Pi BPI-R3 Native NVMe Firmware Builder"
echo "=================================================================="
echo "  Target Tag    : ${TAG}"
echo "  Feed Branch   : ${FEED_BRANCH}"
echo "  Checkout Mode : $([[ $SHALLOW_CLONE -eq 1 ]] && echo "SHALLOW CLONE" || echo "LOCAL MIRROR WORKTREE (${OPENWRT_MIRROR})")"
echo "  Worktree      : ${WORKTREE}"
echo "  dl / ccache   : ${DL_DIR} | ${CCACHE_DIR}"
echo "  Seed Config   : ${SEED_CFG}"
echo "  Package Spec  : ${PKG_JSON}"
echo "  Kernel Frag   : ${KFRAG}"
echo "  Secrets Mode  : $([[ $USE_SECRETS -eq 1 ]] && echo "ENABLED (${SECRETS_DIR})" || echo "DISABLED (public)")"
echo "  Output Dir    : ${REL_DIR}"
echo "  Jobs          : -j${JOBS}"
echo "=================================================================="

# ------------------------------------------------------------------------------
# 1. Layer 1: Prepare clean upstream OpenWrt source tree (sharing dl/ & .ccache)
# ------------------------------------------------------------------------------
echo "[1/8] Preparing upstream OpenWrt source tree (${TAG})..."
if [[ "$SHALLOW_CLONE" -eq 1 ]]; then
	if [[ "$CLEAN_WORKTREE" -eq 1 && -d "$WORKTREE" ]]; then
		echo "  Removing existing worktree ${WORKTREE}..."
		rm -rf "$WORKTREE"
	fi
	if [[ ! -d "${WORKTREE}/.git" ]]; then
		echo "  Shallow cloning ${TAG} into ${WORKTREE}..."
		if ! git clone --depth 1 --branch "${TAG}" "${OPENWRT_URL}" "${WORKTREE}"; then
			echo "  Primary clone failed; falling back to ${OPENWRT_FALLBACK_URL}..."
			rm -rf "$WORKTREE"
			git clone --depth 1 --branch "${TAG}" "${OPENWRT_FALLBACK_URL}" "${WORKTREE}"
		fi
	else
		echo "  Reusing existing clone ${WORKTREE}..."
		git -C "$WORKTREE" checkout -- target/linux/mediatek/filogic/ 2>/dev/null || true
	fi
else
	if [[ ! -d "${OPENWRT_MIRROR}/.git" ]]; then
		echo "ERROR: Upstream OpenWrt mirror not found at ${OPENWRT_MIRROR} (pass --shallow-clone or --ci to clone automatically)" >&2
		exit 1
	fi

	git -C "$OPENWRT_MIRROR" fetch --tags origin

	if ! git -C "$OPENWRT_MIRROR" rev-parse --verify "refs/tags/${TAG}" >/dev/null 2>&1; then
		echo "ERROR: Tag '${TAG}' not found in ${OPENWRT_MIRROR}" >&2
		exit 1
	fi

	if [[ "$CLEAN_WORKTREE" -eq 1 && -d "$WORKTREE" ]]; then
		echo "  Removing existing worktree ${WORKTREE}..."
		git -C "$OPENWRT_MIRROR" worktree remove --force "$WORKTREE" 2>/dev/null || rm -rf "$WORKTREE"
		git -C "$OPENWRT_MIRROR" worktree prune
	fi

	if [[ ! -d "$WORKTREE" ]]; then
		git -C "$OPENWRT_MIRROR" worktree prune
		git -C "$OPENWRT_MIRROR" worktree add --detach "$WORKTREE" "refs/tags/${TAG}"
	else
		echo "  Reusing existing worktree ${WORKTREE}; ensuring clean tag checkout..."
		git -C "$WORKTREE" checkout -- target/linux/mediatek/filogic/ 2>/dev/null || true
		git -C "$WORKTREE" checkout --detach "refs/tags/${TAG}"
	fi
fi

mkdir -p "$DL_DIR" "$CCACHE_DIR"
if [[ -n "${CCACHE_MAXSIZE:-}" ]] && command -v ccache >/dev/null 2>&1; then
	CCACHE_DIR="$CCACHE_DIR" ccache -M "$CCACHE_MAXSIZE" >/dev/null || true
fi
[[ -L "${WORKTREE}/dl" ]] || { rm -rf "${WORKTREE}/dl"; ln -s "$DL_DIR" "${WORKTREE}/dl"; }
[[ -L "${WORKTREE}/.ccache" ]] || { rm -rf "${WORKTREE}/.ccache"; ln -s "$CCACHE_DIR" "${WORKTREE}/.ccache"; }

cd "$WORKTREE"

# ------------------------------------------------------------------------------
# 2. Configure & update feeds (derive branch tracking cleanly from feeds.conf.default)
# ------------------------------------------------------------------------------
echo "[2/8] Configuring & updating OpenWrt feeds (${FEED_BRANCH})..."
if [[ "$FEED_BRANCH" == "pinned" ]]; then
	rm -f feeds.conf
else
	sed -E "s/(\^[0-9a-fA-F]+|;[^[:space:]]+)$/;${FEED_BRANCH}/g" feeds.conf.default > feeds.conf
fi

./scripts/feeds update -a
./scripts/feeds install -a

# Backport openwrt/packages@b0e13ef9eb if openwrt-25.12 still carries stale mosquitto 2.0.23 hash
MOSQ_MK="feeds/packages/net/mosquitto/Makefile"
if [[ -f "$MOSQ_MK" ]] && grep -q '^PKG_VERSION:=2.0.23$' "$MOSQ_MK" && grep -q '^PKG_HASH:=47d66fc98d9f8714bdc700dfe690dbe80c9fbe93c00a21b04dc61d00e1667b34$' "$MOSQ_MK"; then
	sed -i 's/^PKG_HASH:=47d66fc98d9f8714bdc700dfe690dbe80c9fbe93c00a21b04dc61d00e1667b34$/PKG_HASH:=dc815cbd9f27db2fa7fcb06390f7ec1d65b5300827f4c1c7402e62ce9cfd5660/' "$MOSQ_MK"
	echo "  Patched mosquitto 2.0.23 PKG_HASH (backport of openwrt/packages@b0e13ef9eb)"
fi

# Stage custom out-of-tree package: onud + luci-app-onu (Mr-T-443/luci-app-onu)
echo "  Staging custom package luci-app-onu (${LUCI_ONU_URL} @ ${LUCI_ONU_REF})..."
ONU_PKG_DST="${WORKTREE}/package/custom/luci-app-onu"
ONU_CLONE_TMP=$(mktemp -d)
rm -rf "${ONU_PKG_DST}"
mkdir -p "${ONU_PKG_DST}"
git clone --depth 1 --branch "${LUCI_ONU_REF}" "${LUCI_ONU_URL}" "${ONU_CLONE_TMP}"
LUCI_ONU_COMMIT=$(git -C "${ONU_CLONE_TMP}" rev-parse HEAD)
cp -a "${ONU_CLONE_TMP}/openwrt/Makefile" "${ONU_CLONE_TMP}/src" "${ONU_CLONE_TMP}/root" "${ONU_CLONE_TMP}/htdocs" "${ONU_PKG_DST}/"
sed -i 's|\$(CURDIR)/\.\./|$(CURDIR)/|g' "${ONU_PKG_DST}/Makefile"
rm -rf "${ONU_CLONE_TMP}"
echo "  Staged luci-app-onu commit: ${LUCI_ONU_COMMIT}"

# Stage custom out-of-tree package: rtcd + luci-app-rtc (Mr-T-443/luci-app-rtc)
echo "  Staging custom package luci-app-rtc (${LUCI_RTC_URL} @ ${LUCI_RTC_REF})..."
RTC_PKG_DST="${WORKTREE}/package/custom/luci-app-rtc"
RTC_CLONE_TMP=$(mktemp -d)
rm -rf "${RTC_PKG_DST}"
mkdir -p "${RTC_PKG_DST}"
git clone --depth 1 --branch "${LUCI_RTC_REF}" "${LUCI_RTC_URL}" "${RTC_CLONE_TMP}"
LUCI_RTC_COMMIT=$(git -C "${RTC_CLONE_TMP}" rev-parse HEAD)
cp -a "${RTC_CLONE_TMP}/openwrt/Makefile" "${RTC_CLONE_TMP}/src" "${RTC_CLONE_TMP}/root" "${RTC_CLONE_TMP}/htdocs" "${RTC_PKG_DST}/"
sed -i 's|\$(CURDIR)/\.\./|$(CURDIR)/|g' "${RTC_PKG_DST}/Makefile"
rm -rf "${RTC_CLONE_TMP}"
# Refresh package metadata index so defconfig always discovers custom packages
rm -rf "${WORKTREE}/tmp/.packageinfo" "${WORKTREE}/tmp/info"
echo "  Staged luci-app-rtc commit: ${LUCI_RTC_COMMIT}"

# ------------------------------------------------------------------------------
# 3. Apply version-agnostic kernel config fragment & custom kernel patches
# ------------------------------------------------------------------------------
echo "[3/8] Applying version-agnostic NVMe, ext4, zero-power-save kernel fragment & kernel patches..."
git checkout -- target/linux/mediatek/filogic/config-* target/linux/mediatek/patches-* 2>/dev/null || true
git clean -fd target/linux/mediatek/patches-* 2>/dev/null || true
KCFG=$(ls -1 target/linux/mediatek/filogic/config-* | sort -V | tail -n 1)
KVER_MM="${KCFG##*config-}"
echo "  Target kernel config: ${KCFG} (kernel ${KVER_MM})"

KPATCH_SRC="${REPO_DIR}/patches/kernel"
KPATCH_DST="target/linux/mediatek/patches-${KVER_MM}"
APPLIED_KPATCHES=()
if [[ -d "$KPATCH_SRC" ]]; then
	shopt -s nullglob
	KPATCH_FILES=("${KPATCH_SRC}"/*.patch)
	shopt -u nullglob
	if [[ ${#KPATCH_FILES[@]} -gt 0 ]]; then
		if [[ ! -d "$KPATCH_DST" ]]; then
			echo "ERROR: Target kernel patch directory not found: ${KPATCH_DST}" >&2
			exit 1
		fi
		for p in "${KPATCH_FILES[@]}"; do
			pbase=$(basename "$p")
			cp -a "$p" "${KPATCH_DST}/${pbase}"
			APPLIED_KPATCHES+=("$pbase")
			echo "  Staged kernel patch: ${KPATCH_DST}/${pbase}"
		done
	fi
fi

python3 - "$KCFG" "$KFRAG" << 'PY_EOF'
import sys, re

kcfg_path, frag_path = sys.argv[1], sys.argv[2]
lines = open(kcfg_path, 'r', encoding='utf-8').readlines()
frag_entries = []

for raw in open(frag_path, 'r', encoding='utf-8'):
    s = raw.strip()
    if not s or (s.startswith('#') and not s.endswith('is not set')):
        continue
    m = re.match(r'^(?:# )?(CONFIG_[A-Za-z0-9_]+)(?:=| is not set)', s)
    if m:
        frag_entries.append((m.group(1), s))

frag_map = dict(frag_entries)
seen = set()
out = []

for line in lines:
    m = re.match(r'^(?:# )?(CONFIG_[A-Za-z0-9_]+)(?:=| is not set)', line.strip())
    if m and m.group(1) in frag_map:
        key = m.group(1)
        if key not in seen:
            out.append(frag_map[key] + '\n')
            seen.add(key)
    else:
        out.append(line)

for key, val in frag_entries:
    if key not in seen:
        out.append(val + '\n')
        seen.add(key)

with open(kcfg_path, 'w', encoding='utf-8') as f:
    f.writelines(out)
print(f"  Applied {len(frag_entries)} kernel options cleanly to {kcfg_path}")
PY_EOF

# ------------------------------------------------------------------------------
# 4. Assemble Layer 2 (public configs/) + Layer 3 (private ~/.bpi-r3-secrets/)
# ------------------------------------------------------------------------------
echo "[4/8] Assembling files/ overlay..."
rm -rf files
mkdir -p files
cp -a "${REPO_DIR}/configs/." files/

find files -name '*.example' -delete

if [[ "$USE_SECRETS" -eq 1 ]]; then
	if [[ ! -d "$SECRETS_DIR" ]]; then
		echo "ERROR: Secrets directory not found: ${SECRETS_DIR}" >&2
		echo "       Run with --no-secrets for a public image, or populate ${SECRETS_DIR}." >&2
		exit 1
	fi
	echo "  Merging private local overlay from ${SECRETS_DIR}..."
	mkdir -p files/root/.ssh files/etc/ssh files/etc/mosquitto files/etc/samba files/usr/share/bpi-r3

	[[ -f "${SECRETS_DIR}/root/.ssh/authorized_keys" ]] && cp -a "${SECRETS_DIR}/root/.ssh/authorized_keys" files/root/.ssh/authorized_keys
	for k in ssh_host_ed25519_key ssh_host_ed25519_key.pub ssh_host_rsa_key ssh_host_rsa_key.pub; do
		[[ -f "${SECRETS_DIR}/etc/ssh/${k}" ]] && cp -a "${SECRETS_DIR}/etc/ssh/${k}" "files/etc/ssh/${k}"
	done
	[[ -f "${SECRETS_DIR}/etc/mosquitto/passwd" ]] && cp -a "${SECRETS_DIR}/etc/mosquitto/passwd" files/etc/mosquitto/passwd
	[[ -f "${SECRETS_DIR}/etc/samba/smbpasswd" ]] && cp -a "${SECRETS_DIR}/etc/samba/smbpasswd" files/etc/samba/smbpasswd
	[[ -f "${SECRETS_DIR}/etc/samba/secrets.tdb" ]] && cp -a "${SECRETS_DIR}/etc/samba/secrets.tdb" files/etc/samba/secrets.tdb
	[[ -f "${SECRETS_DIR}/usr/share/bpi-r3/root.shadow.hash" ]] && cp -a "${SECRETS_DIR}/usr/share/bpi-r3/root.shadow.hash" files/usr/share/bpi-r3/root.shadow.hash
	if [[ -f "${SECRETS_DIR}/etc/asterisk/pjsip.conf" ]]; then
		mkdir -p files/etc/asterisk
		cp -a "${SECRETS_DIR}/etc/asterisk/pjsip.conf" files/etc/asterisk/pjsip.conf
	fi
	if [[ -f "${SECRETS_DIR}/etc/asterisk/extensions.conf" ]]; then
		mkdir -p files/etc/asterisk
		cp -a "${SECRETS_DIR}/etc/asterisk/extensions.conf" files/etc/asterisk/extensions.conf
	fi
fi

mkdir -p files/root/.ssh
chmod 750 files/root
chmod 700 files/root/.ssh
[[ -f files/root/.ssh/authorized_keys ]] && chmod 600 files/root/.ssh/authorized_keys
[[ -f files/etc/mosquitto/passwd ]] && chmod 600 files/etc/mosquitto/passwd
[[ -f files/etc/samba/smbpasswd ]] && chmod 600 files/etc/samba/smbpasswd
[[ -f files/etc/samba/secrets.tdb ]] && chmod 600 files/etc/samba/secrets.tdb
[[ -f files/usr/share/bpi-r3/root.shadow.hash ]] && chmod 600 files/usr/share/bpi-r3/root.shadow.hash
[[ -f files/etc/asterisk/pjsip.conf ]] && chmod 640 files/etc/asterisk/pjsip.conf
for k in files/etc/ssh/ssh_host_*_key; do [[ -f "$k" ]] && chmod 600 "$k"; done
for k in files/etc/ssh/ssh_host_*_key.pub; do [[ -f "$k" ]] && chmod 644 "$k"; done
chmod 755 files/etc/uci-defaults/* files/etc/init.d/* files/etc/hotplug.d/iface/* files/etc/hotplug.d/ntp/* files/usr/local/bin/*.sh 2>/dev/null || true
chmod 644 files/lib/upgrade/*.sh 2>/dev/null || true

# ------------------------------------------------------------------------------
# 5. Expand minimal seed diffconfig & strictly enforce config/packages.json
# ------------------------------------------------------------------------------
echo "[5/8] Expanding seed config & verifying package exclusions..."
cp -f "$SEED_CFG" .config
make defconfig

EXCL_LIST=(
	CONFIG_TARGET_ROOTFS_INITRAMFS
	CONFIG_DRIVER_11AC_SUPPORT
	CONFIG_DRIVER_11AX_SUPPORT
)
if [[ -f "$PKG_JSON" ]]; then
	while IFS= read -r pkg; do
		[[ -n "$pkg" ]] && EXCL_LIST+=("CONFIG_PACKAGE_${pkg}")
	done < <(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print('\n'.join(d['packages']['excluded']))" "$PKG_JSON")
fi

for excl in "${EXCL_LIST[@]}"; do
	sed -i "s/^${excl}=y/# ${excl} is not set/" .config
done
make defconfig

# Second pass in case defconfig re-enabled a default-y wireless/target package
for excl in "${EXCL_LIST[@]}"; do
	sed -i "s/^${excl}=y/# ${excl} is not set/" .config
done
make defconfig

FAILED_EXCL=0
for excl in "${EXCL_LIST[@]}"; do
	if grep -q "^${excl}=y" .config; then
		echo "ERROR: Excluded symbol ${excl} is still enabled after defconfig!" >&2
		FAILED_EXCL=1
	fi
done
if [[ "$FAILED_EXCL" -ne 0 ]]; then
	exit 1
fi

# Fast-fail verification: confirm every selected package in config/packages.json is enabled in .config
if [[ -f "$PKG_JSON" ]]; then
	python3 - "$PKG_JSON" .config << 'PY_REQ'
import json, re, sys

spec = json.load(open(sys.argv[1], encoding='utf-8'))
cfg = open(sys.argv[2], encoding='utf-8').read()
enabled = set(re.findall(r'^CONFIG_PACKAGE_([A-Za-z0-9_.+-]+)=y$', cfg, re.M))

# Some core/base-system packages are always built or provided under a different Kconfig symbol
always_builtin = {'base-files', 'busybox', 'libc', 'libgcc', 'kernel'}
req = sorted(set(spec['packages']['retained_default'] + spec['packages']['added'] + spec['packages'].get('custom_added', [])))
missing = [p for p in req if p not in enabled and p not in always_builtin]
if missing:
    print("ERROR: Required package(s) from config/packages.json were NOT enabled after defconfig:", file=sys.stderr)
    for p in missing:
        print(f"  - CONFIG_PACKAGE_{p}", file=sys.stderr)
    sys.exit(1)
print(f"  Verified all {len(req)} selected packages are enabled in .config.")
PY_REQ
fi
echo "  Config expanded and all ${#EXCL_LIST[@]} exclusions verified cleanly."

# ------------------------------------------------------------------------------
# 6. Download sources & compile from scratch
# ------------------------------------------------------------------------------
echo "[6/8] Downloading sources (-j8)..."
make tools/flock/compile tools/zstd/compile -j"${JOBS}"
for dl_target in tools/download toolchain/download package/download target/download; do
	if ! make "${dl_target}" -j8; then
		echo "Warning: ${dl_target} hit an error; retrying single-threaded with V=s..." >&2
		make "${dl_target}" -j1 V=s
	fi
done

echo "[7/8] Compiling OpenWrt ${TAG} (-j${JOBS} with shared ccache)..."
BUILD_START=$(date +%s)
if ! make -j"${JOBS}"; then
	echo "ERROR: Parallel compilation failed; re-running single-threaded with V=s for diagnostics..." >&2
	make -j1 V=s
	exit 1
fi
BUILD_END=$(date +%s)
echo "  Compilation finished in $(( (BUILD_END - BUILD_START) / 60 ))m $(( (BUILD_END - BUILD_START) % 60 ))s."

# ------------------------------------------------------------------------------
# 7. Package lean Native NVMe FIT (.itb), NVMe sysupgrade bundle (.tar) & release artifacts
# ------------------------------------------------------------------------------
echo "[8/8] Packing Native NVMe FIT (.itb), NVMe sysupgrade bundle & generating release artifacts..."
mkdir -p "$REL_DIR"

LINUX_DIR="${WORKTREE}/build_dir/target-aarch64_cortex-a53_musl/linux-mediatek_filogic"
KVER_LABEL=$(basename "$KCFG" | sed 's/^config-/Linux-/')

cat > "${REL_DIR}/openwrt-bpi-r3-nvme.its" << ITS_EOF
/dts-v1/;

/ {
	description = "ARM64 OpenWrt ${TAG} Stable Native NVMe FIT (Kernel + DTB + Overlays)";
	#address-cells = <1>;

	images {
		kernel-1 {
			description = "ARM64 OpenWrt ${TAG} ${KVER_LABEL}";
			data = /incbin/("${LINUX_DIR}/bananapi_bpi-r3-kernel.bin");
			type = "kernel";
			arch = "arm64";
			os = "linux";
			compression = "gzip";
			load = <0x44000000>;
			entry = <0x44000000>;
			hash-1 { algo = "crc32"; };
			hash-2 { algo = "sha1"; };
		};

		fdt-1 {
			description = "ARM64 OpenWrt bananapi_bpi-r3 device tree blob";
			data = /incbin/("${LINUX_DIR}/image-mt7986a-bananapi-bpi-r3.dtb");
			type = "flat_dt";
			load = <0x43f00000>;
			arch = "arm64";
			compression = "none";
			hash-1 { algo = "crc32"; };
			hash-2 { algo = "sha1"; };
		};

		fdt-mt7986a-bananapi-bpi-r3-emmc {
			description = "ARM64 OpenWrt bananapi_bpi-r3 overlay emmc";
			data = /incbin/("${LINUX_DIR}/image-mt7986a-bananapi-bpi-r3-emmc.dtbo");
			type = "flat_dt";
			arch = "arm64";
			compression = "none";
			hash-1 { algo = "crc32"; };
			hash-2 { algo = "sha1"; };
		};

		fdt-mt7986a-bananapi-bpi-r3-nand {
			description = "ARM64 OpenWrt bananapi_bpi-r3 overlay nand";
			data = /incbin/("${LINUX_DIR}/image-mt7986a-bananapi-bpi-r3-nand.dtbo");
			type = "flat_dt";
			arch = "arm64";
			compression = "none";
			hash-1 { algo = "crc32"; };
			hash-2 { algo = "sha1"; };
		};

		fdt-mt7986a-bananapi-bpi-r3-nor {
			description = "ARM64 OpenWrt bananapi_bpi-r3 overlay nor";
			data = /incbin/("${LINUX_DIR}/image-mt7986a-bananapi-bpi-r3-nor.dtbo");
			type = "flat_dt";
			arch = "arm64";
			compression = "none";
			hash-1 { algo = "crc32"; };
			hash-2 { algo = "sha1"; };
		};

		fdt-mt7986a-bananapi-bpi-r3-sd {
			description = "ARM64 OpenWrt bananapi_bpi-r3 overlay sd";
			data = /incbin/("${LINUX_DIR}/image-mt7986a-bananapi-bpi-r3-sd.dtbo");
			type = "flat_dt";
			arch = "arm64";
			compression = "none";
			hash-1 { algo = "crc32"; };
			hash-2 { algo = "sha1"; };
		};
	};

	configurations {
		default = "config-mt7986a-bananapi-bpi-r3";
		config-mt7986a-bananapi-bpi-r3 {
			description = "OpenWrt ${TAG} bananapi_bpi-r3 (Native NVMe)";
			kernel = "kernel-1";
			fdt = "fdt-1";
		};
		mt7986a-bananapi-bpi-r3-emmc {
			description = "OpenWrt bananapi_bpi-r3 overlay emmc";
			fdt = "fdt-mt7986a-bananapi-bpi-r3-emmc";
		};
		mt7986a-bananapi-bpi-r3-nand {
			description = "OpenWrt bananapi_bpi-r3 overlay nand";
			fdt = "fdt-mt7986a-bananapi-bpi-r3-nand";
		};
		mt7986a-bananapi-bpi-r3-nor {
			description = "OpenWrt bananapi_bpi-r3 overlay nor";
			fdt = "fdt-mt7986a-bananapi-bpi-r3-nor";
		};
		mt7986a-bananapi-bpi-r3-sd {
			description = "OpenWrt bananapi_bpi-r3 overlay sd";
			fdt = "fdt-mt7986a-bananapi-bpi-r3-sd";
		};
	};
};
ITS_EOF

mkimage -f "${REL_DIR}/openwrt-bpi-r3-nvme.its" "${REL_DIR}/openwrt-bpi-r3-nvme.itb"

cp -a bin/targets/mediatek/filogic/openwrt-mediatek-filogic-bananapi_bpi-r3-* "${REL_DIR}/"
cp -a "${REPO_DIR}/uEnv.txt" "${REL_DIR}/uEnv.txt"
cp -a .config "${REL_DIR}/full.config"
cp -a "$KCFG" "${REL_DIR}/kernel.config"
./scripts/diffconfig.sh > "${REL_DIR}/diffconfig.actual"

# Export full sorted installed package manifest from rootfs
ROOTFS_TAR="${REL_DIR}/openwrt-mediatek-filogic-bananapi_bpi-r3-rootfs.tar.gz"
tar -xzOf "$ROOTFS_TAR" ./lib/apk/db/installed \
	| awk '/^P:/{p=substr($0,3)} /^V:/{v=substr($0,3); print p " - " v}' \
	| LC_ALL=C sort > "${REL_DIR}/packages.manifest"

# Build LuCI & CLI compatible Native NVMe sysupgrade bundle with OpenWrt fwtool metadata
NVME_SYSUPG_NAME="openwrt-${VER}-mediatek-filogic-bananapi_bpi-r3-nvme-sysupgrade.tar"
NVME_SYSUPG_PATH="${REL_DIR}/${NVME_SYSUPG_NAME}"
SQUASHFS_SYSUPG="${REL_DIR}/openwrt-mediatek-filogic-bananapi_bpi-r3-squashfs-sysupgrade.itb"
HOST_FWTOOL="${WORKTREE}/staging_dir/host/bin/fwtool"

BUNDLE_TMP=$(mktemp -d)
trap 'rm -rf "$BUNDLE_TMP"' EXIT
mkdir -p "${BUNDLE_TMP}/nvme-sysupgrade"
cp -a "${REL_DIR}/openwrt-bpi-r3-nvme.itb" "${BUNDLE_TMP}/nvme-sysupgrade/openwrt-bpi-r3-nvme.itb"
cp -a "$ROOTFS_TAR" "${BUNDLE_TMP}/nvme-sysupgrade/rootfs.tar.gz"
cp -a "${REL_DIR}/uEnv.txt" "${BUNDLE_TMP}/nvme-sysupgrade/uEnv.txt"
(
	cd "${BUNDLE_TMP}/nvme-sysupgrade"
	sha256sum openwrt-bpi-r3-nvme.itb rootfs.tar.gz uEnv.txt > SHA256SUMS
)
tar --sort=name --owner=0 --group=0 --numeric-owner -cf "$NVME_SYSUPG_PATH" -C "$BUNDLE_TMP" nvme-sysupgrade

if [[ -x "$HOST_FWTOOL" && -f "$SQUASHFS_SYSUPG" ]]; then
	"$HOST_FWTOOL" -i "${BUNDLE_TMP}/sysupgrade.meta" "$SQUASHFS_SYSUPG"
	"$HOST_FWTOOL" -I "${BUNDLE_TMP}/sysupgrade.meta" "$NVME_SYSUPG_PATH"
	echo "  Embedded OpenWrt fwtool metadata into ${NVME_SYSUPG_NAME}:"
	cat "${BUNDLE_TMP}/sysupgrade.meta"
	echo ""
else
	echo "ERROR: Host fwtool (${HOST_FWTOOL}) or squashfs sysupgrade image missing; cannot stamp NVMe sysupgrade metadata!" >&2
	exit 1
fi

{
	echo "built_at=$(date -Iseconds)"
	echo "openwrt_tag=${TAG}"
	echo "openwrt_commit=$(git rev-parse HEAD)"
	echo "openwrt_commit_subject=$(git log -1 --format=%s)"
	echo "kernel_config=${KVER_LABEL}"
	echo "kernel_patches=${APPLIED_KPATCHES[*]:-none}"
	echo "luci_app_onu=${LUCI_ONU_COMMIT} (${LUCI_ONU_URL}#${LUCI_ONU_REF})"
	echo "luci_app_rtc=${LUCI_RTC_COMMIT} (${LUCI_RTC_URL}#${LUCI_RTC_REF})"
	echo "feed_branch=${FEED_BRANCH}"
	echo "baked_packages=$(wc -l < "${REL_DIR}/packages.manifest")"
	for fd in feeds/packages feeds/luci feeds/routing feeds/telephony feeds/video; do
		[[ -d "${fd}/.git" ]] && echo "${fd}=$(git -C "$fd" rev-parse HEAD) ($(git -C "$fd" log -1 --format=%s))"
	done
} > "${REL_DIR}/build-provenance.txt"

(
	cd "$REL_DIR"
	sha256sum \
		"$NVME_SYSUPG_NAME" \
		openwrt-bpi-r3-nvme.itb \
		openwrt-mediatek-filogic-bananapi_bpi-r3-rootfs.tar.gz \
		openwrt-mediatek-filogic-bananapi_bpi-r3-squashfs-sysupgrade.itb \
		openwrt-mediatek-filogic-bananapi_bpi-r3-sdcard.img.gz \
		uEnv.txt \
		packages.manifest \
		build-provenance.txt \
		diffconfig.actual \
		kernel.config > SHA256SUMS
)

if [[ -z "$OUTPUT_DIR" ]]; then
	ln -sfn "$REL_DIR" "${REPO_DIR}/releases/latest"
fi

AUDIT_FLAG="--expect-secrets"
[[ "$USE_SECRETS" -eq 0 ]] && AUDIT_FLAG="--expect-no-secrets"
FWTOOL_BIN="$HOST_FWTOOL" "${REPO_DIR}/scripts/audit-image.sh" "$REL_DIR" "$AUDIT_FLAG"

echo ""
echo "=== CCACHE STATS ==="
CCACHE_DIR="$CCACHE_DIR" ccache -s | grep -E "Hits:|Misses:|Cache size" || true
echo ""
echo "=== BUILD COMPLETE: ${REL_DIR} ==="
ls -lh "$NVME_SYSUPG_PATH" "${REL_DIR}/openwrt-bpi-r3-nvme.itb" "$ROOTFS_TAR"
