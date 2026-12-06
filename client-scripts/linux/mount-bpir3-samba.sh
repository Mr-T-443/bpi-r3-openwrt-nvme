#!/usr/bin/env bash
# Universal Linux Samba (SMB3) Auto-Discovery & Persistent Mount Script for Banana Pi BPI-R3 NAS
# Supports Debian/Ubuntu (apt), Fedora/RHEL (dnf/yum), Arch (pacman), openSUSE (zypper), Alpine (apk).
#
# Features:
#   - Automatically installs cifs-utils (and avahi-utils when available)
#   - Auto-discovers bpir3.lan / bpir3.local / bpir3 / 192.168.1.1 over IPv4 & IPv6 (TCP 445)
#   - Prompts securely for credentials (hidden input) -> /etc/samba/credentials-bpir3 (chmod 600)
#   - Configures persistent, non-blocking systemd automount in /etc/fstab (auto-reconnects after reboot)
#   - Verifies full Read/Write access as the invoking non-root user
#
# Usage:
#   sudo ./mount-bpir3-samba.sh                           # Mount 'share' at /mnt/bpir3/share
#   sudo ./mount-bpir3-samba.sh --share both              # Mount 'share' & 'downloads' under /mnt/bpir3/
#   sudo ./mount-bpir3-samba.sh --host bpir3.lan --mount-base /mnt/nas

set -euo pipefail

SHARE_MODE="share"
MOUNT_BASE="/mnt/bpir3"
CUSTOM_HOST=""
CRED_FILE="/etc/samba/credentials-bpir3"

while [[ $# -gt 0 ]]; do
	case "$1" in
		--share)      SHARE_MODE="${2:?Specify share|downloads|both}"; shift 2 ;;
		--mount-base) MOUNT_BASE="${2:?Specify mount base dir}"; shift 2 ;;
		--host)       CUSTOM_HOST="${2:?Specify hostname or IP}"; shift 2 ;;
		-h|--help)
			grep '^#' "$0" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*) echo "Unknown option: $1"; exit 1 ;;
	esac
done

if [[ "${EUID}" -ne 0 ]]; then
	echo "Re-running with sudo..."
	exec sudo -E bash "$0" "$@"
fi

TARGET_USER="${SUDO_USER:-root}"
TARGET_UID="$(id -u "$TARGET_USER")"
TARGET_GID="$(id -g "$TARGET_USER")"

echo "=== Banana Pi BPI-R3 NVMe NAS — Universal Linux SMB3 Setup ==="
echo "Local user for R/W ownership: ${TARGET_USER} (uid=${TARGET_UID}, gid=${TARGET_GID})"

# 1. Install CIFS client dependencies automatically
install_deps() {
	if command -v mount.cifs >/dev/null 2>&1; then
		echo "[OK] cifs-utils already installed."
		return 0
	fi
	echo "Installing cifs-utils..."
	if command -v apt-get >/dev/null 2>&1; then
		apt-get update -qq && apt-get install -y cifs-utils avahi-utils
	elif command -v dnf >/dev/null 2>&1; then
		dnf install -y cifs-utils avahi-tools
	elif command -v yum >/dev/null 2>&1; then
		yum install -y cifs-utils avahi-tools
	elif command -v pacman >/dev/null 2>&1; then
		pacman -Sy --noconfirm cifs-utils avahi
	elif command -v zypper >/dev/null 2>&1; then
		zypper --non-interactive install cifs-utils avahi-utils
	elif command -v apk >/dev/null 2>&1; then
		apk add cifs-utils
	else
		echo "ERROR: Unsupported package manager. Install 'cifs-utils' manually and re-run."
		exit 1
	fi
}

install_deps

# 2. Discover reachable BPI-R3 host over IPv4 & IPv6 (TCP 445)
test_host_445() {
	local h="$1"
	python3 - "$h" << 'PY' 2>/dev/null || return 1
import socket, sys
host = sys.argv[1]
try:
    infos = socket.getaddrinfo(host, 445, 0, socket.SOCK_STREAM)
except Exception:
    sys.exit(1)
v4, v6 = [], []
for fam, st, pr, _, sa in infos:
    s = socket.socket(fam, st, pr)
    s.settimeout(1.5)
    try:
        s.connect(sa)
        (v4 if fam == socket.AF_INET else v6).append(sa[0])
    except Exception:
        pass
    finally:
        s.close()
if not (v4 or v6):
    sys.exit(1)
print(f"v4={','.join(dict.fromkeys(v4))} v6={','.join(dict.fromkeys(v6))}")
PY
}

CANDIDATES=()
if [[ -n "$CUSTOM_HOST" ]]; then
	CANDIDATES=("$CUSTOM_HOST")
else
	CANDIDATES=("bpir3.lan" "bpir3.local" "bpir3" "192.168.1.1")
fi

RESOLVED_HOST=""
RESOLVED_INFO=""
for cand in "${CANDIDATES[@]}"; do
	echo "Probing ${cand}:445 (IPv4 & IPv6)..."
	if info=$(test_host_445 "$cand"); then
		RESOLVED_HOST="$cand"
		RESOLVED_INFO="$info"
		break
	fi
done

if [[ -z "$RESOLVED_HOST" ]]; then
	echo "ERROR: Could not reach BPI-R3 Samba (TCP 445) via: ${CANDIDATES[*]}"
	exit 1
fi
echo "[OK] Discovered BPI-R3 at ${RESOLVED_HOST} (${RESOLVED_INFO})"

# 3. Collect credentials securely and save root-only chmod 600 file
mkdir -p /etc/samba
chmod 755 /etc/samba
read -r -p "Samba username for //${RESOLVED_HOST}: " SMB_USER
[[ -n "$SMB_USER" ]] || { echo "ERROR: Username cannot be empty."; exit 1; }
read -r -s -p "Samba password for ${SMB_USER}: " SMB_PASS
echo ""
[[ -n "$SMB_PASS" ]] || { echo "ERROR: Password cannot be empty."; exit 1; }

umask 077
cat > "$CRED_FILE" << EOF
username=${SMB_USER}
password=${SMB_PASS}
EOF
chown root:root "$CRED_FILE"
chmod 600 "$CRED_FILE"
unset SMB_PASS
echo "[OK] Stored credentials securely in ${CRED_FILE} (root-only 0600)."

# 4. Configure persistent fstab automounts & test full Read/Write
SHARES=()
case "$SHARE_MODE" in
	share)     SHARES=("share") ;;
	downloads) SHARES=("downloads") ;;
	both)      SHARES=("share" "downloads") ;;
	*)         echo "ERROR: --share must be share, downloads, or both"; exit 1 ;;
esac

USE_SYSTEMD=0
[[ -d /run/systemd/system ]] && USE_SYSTEMD=1

for s in "${SHARES[@]}"; do
	MNT="${MOUNT_BASE}/${s}"
	UNC="//${RESOLVED_HOST}/${s}"
	mkdir -p "$MNT"

	# Remove any previous fstab line for this mountpoint
	grep -v "[[:space:]]${MNT}[[:space:]]" /etc/fstab > /tmp/fstab.bpir3.new
	mv /tmp/fstab.bpir3.new /etc/fstab

	OPTS="credentials=${CRED_FILE},uid=${TARGET_UID},gid=${TARGET_GID},iocharset=utf8,vers=3.1.1,file_mode=0664,dir_mode=0775,nofail,_netdev"
	if [[ "$USE_SYSTEMD" -eq 1 ]]; then
		OPTS="${OPTS},x-systemd.automount,x-systemd.idle-timeout=300,x-systemd.device-timeout=10,x-systemd.mount-timeout=15"
	fi

	echo "${UNC} ${MNT} cifs ${OPTS} 0 0" >> /etc/fstab
	echo "[OK] Added persistent mount entry: ${UNC} -> ${MNT}"

	umount -l "$MNT" 2>/dev/null || true
done

if [[ "$USE_SYSTEMD" -eq 1 ]]; then
	systemctl daemon-reload
	for s in "${SHARES[@]}"; do
		UNIT=$(systemd-escape --path --suffix=automount "${MOUNT_BASE}/${s}")
		systemctl restart "$UNIT" 2>/dev/null || true
	done
fi

for s in "${SHARES[@]}"; do
	MNT="${MOUNT_BASE}/${s}"
	mountpoint -q "$MNT" || mount "$MNT"

	# Verify full Read/Write access as TARGET_USER
	TEST_FILE="${MNT}/.bpir3-rw-test-$$.tmp"
	PAYLOAD="BPI-R3 SMB3 RW test $(date -Iseconds)"
	su -s /bin/sh "$TARGET_USER" -c "printf '%s\n' '${PAYLOAD}' > '${TEST_FILE}'"
	READBACK=$(su -s /bin/sh "$TARGET_USER" -c "cat '${TEST_FILE}'")
	su -s /bin/sh "$TARGET_USER" -c "rm -f '${TEST_FILE}'"
	[[ "$READBACK" == "$PAYLOAD" ]] || { echo "ERROR: R/W verification failed on ${MNT}"; exit 1; }
	echo "[PASS] ${MNT} mounted (SMB 3.1.1) with verified Read/Write access for ${TARGET_USER}!"
done

echo ""
echo "=== Active BPI-R3 CIFS Mounts ==="
mount -t cifs | grep "${MOUNT_BASE}" || true
