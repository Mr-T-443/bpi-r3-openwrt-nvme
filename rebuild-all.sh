#!/usr/bin/env bash
# Compatibility wrapper — delegates to the Three-Layer reproducible builder scripts/build-firmware.sh
# Usage:
#   ./rebuild-all.sh                    # Build v25.12.6 with ~/.bpi-r3-secrets
#   ./rebuild-all.sh --clean-worktree   # Clean scratch rebuild
#   ./rebuild-all.sh --tag v25.12.7     # Build newer stable OpenWrt release
#   ./rebuild-all.sh --no-secrets       # Build public sanitized image

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec "${SCRIPT_DIR}/scripts/build-firmware.sh" "$@"
