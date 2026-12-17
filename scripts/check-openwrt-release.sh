#!/usr/bin/env bash
# ==============================================================================
# Banana Pi BPI-R3 — Upstream Stable OpenWrt Release Detector & Deduplicator
# ==============================================================================
# Queries official upstream OpenWrt releases, filters strictly for stable releases
# (vX.Y.Z — never SNAPSHOT, prereleases, or -rc*), checks whether a GitHub Release
# already exists for that tag, and emits outputs for GitHub Actions or local CLI.
#
# Usage:
#   ./scripts/check-openwrt-release.sh
#   ./scripts/check-openwrt-release.sh --repo Mr-T-443/bpi-r3-openwrt-nvme
#   ./scripts/check-openwrt-release.sh --tag v25.12.7
#   ./scripts/check-openwrt-release.sh --force --github-output "$GITHUB_OUTPUT"

set -euo pipefail

GH_REPO="${GITHUB_REPOSITORY:-}"
REQUESTED_TAG=""
MIN_TAG="v25.12.6"
STABLE_REGEX='^v[0-9]+\.[0-9]+\.[0-9]+$'
FORCE=0
GH_OUTPUT=""

VERSIONS_JSON_URL="https://downloads.openwrt.org/.versions.json"
PRIMARY_URL="https://git.openwrt.org/openwrt/openwrt.git"
FALLBACK_URL="https://github.com/openwrt/openwrt.git"

while [[ $# -gt 0 ]]; do
	case "$1" in
		--repo)          GH_REPO="$2"; shift 2 ;;
		--tag)           REQUESTED_TAG="$2"; shift 2 ;;
		--min-tag)       MIN_TAG="$2"; shift 2 ;;
		--series-regex)  STABLE_REGEX="$2"; shift 2 ;;
		--force)         FORCE=1; shift ;;
		--github-output) GH_OUTPUT="$2"; shift 2 ;;
		-h|--help)
			sed -n '2,15p' "$0"
			exit 0
			;;
		*)
			echo "ERROR: Unknown option: $1" >&2
			exit 1
			;;
	esac
done

emit_output() {
	local key="$1" val="$2"
	echo "${key}=${val}"
	if [[ -n "$GH_OUTPUT" ]]; then
		echo "${key}=${val}" >> "$GH_OUTPUT"
	fi
}

fetch_stable_tags() {
	local raw=""
	if raw=$(git ls-remote --tags --refs "$PRIMARY_URL" 2>/dev/null) && [[ -n "$raw" ]]; then
		:
	elif raw=$(git ls-remote --tags --refs "$FALLBACK_URL" 2>/dev/null) && [[ -n "$raw" ]]; then
		echo "Notice: Fell back to GitHub mirror for upstream tag lookup." >&2
	else
		echo "ERROR: Failed to fetch tags from upstream OpenWrt repositories." >&2
		exit 1
	fi
	printf '%s\n' "$raw" \
		| awk '{sub("refs/tags/", "", $2); print $2}' \
		| grep -E "$STABLE_REGEX" \
		| sort -V
}

fetch_official_stable_version() {
	local ver=""
	ver=$(curl -fsSL --retry 2 --connect-timeout 10 "$VERSIONS_JSON_URL" 2>/dev/null \
		| python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('stable_version',''))" 2>/dev/null || true)
	if [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
		echo "v${ver}"
	fi
}

if [[ -z "$GH_REPO" ]] && command -v gh >/dev/null 2>&1; then
	GH_REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)
fi

STABLE_TAGS=$(fetch_stable_tags)
if [[ -z "$STABLE_TAGS" ]]; then
	echo "ERROR: No stable OpenWrt tags matched regex '${STABLE_REGEX}'." >&2
	exit 1
fi

if [[ -n "$REQUESTED_TAG" ]]; then
	if [[ ! "$REQUESTED_TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
		echo "ERROR: Requested tag '${REQUESTED_TAG}' is not a stable release (expected vX.Y.Z; snapshots and RCs are rejected)." >&2
		exit 1
	fi
	if ! printf '%s\n' "$STABLE_TAGS" | grep -qx "$REQUESTED_TAG"; then
		echo "ERROR: Requested stable tag '${REQUESTED_TAG}' does not exist in upstream OpenWrt." >&2
		exit 1
	fi
	TARGET_TAG="$REQUESTED_TAG"
else
	# Prefer officially announced downloads.openwrt.org stable_version when present in git tags
	# (avoids racing partially-published upstream tags before mirrors & feeds settle).
	OFFICIAL_TAG=$(fetch_official_stable_version || true)
	if [[ -n "$OFFICIAL_TAG" ]] && printf '%s\n' "$STABLE_TAGS" | grep -qx "$OFFICIAL_TAG"; then
		TARGET_TAG="$OFFICIAL_TAG"
	else
		TARGET_TAG=$(printf '%s\n' "$STABLE_TAGS" | tail -n 1)
	fi
fi

# Enforce minimum supported version floor (never build legacy < MIN_TAG)
LOWEST=$(printf '%s\n%s\n' "$MIN_TAG" "$TARGET_TAG" | sort -V | head -n 1)
if [[ "$LOWEST" != "$MIN_TAG" ]]; then
	echo "ERROR: Target tag '${TARGET_TAG}' is older than minimum supported baseline '${MIN_TAG}'." >&2
	exit 1
fi

RELEASE_EXISTS="false"
if [[ -n "$GH_REPO" ]] && command -v gh >/dev/null 2>&1; then
	GH_OUT=""
	if GH_OUT=$(gh release view "$TARGET_TAG" --repo "$GH_REPO" 2>&1); then
		RELEASE_EXISTS="true"
	elif printf '%s\n' "$GH_OUT" | grep -qiE 'release not found|HTTP 404'; then
		RELEASE_EXISTS="false"
	else
		echo "ERROR: Failed to query GitHub Releases for ${GH_REPO} (${TARGET_TAG}): ${GH_OUT}" >&2
		exit 1
	fi
else
	echo "Notice: gh CLI or --repo unavailable; skipping GitHub Release existence check." >&2
fi

SHOULD_BUILD="true"
SKIP_REASON=""

if [[ "$RELEASE_EXISTS" == "true" && "$FORCE" -eq 0 ]]; then
	SHOULD_BUILD="false"
	SKIP_REASON="GitHub Release ${TARGET_TAG} already exists (duplicate build skipped)"
fi

emit_output "target_tag" "$TARGET_TAG"
emit_output "release_exists" "$RELEASE_EXISTS"
emit_output "should_build" "$SHOULD_BUILD"
emit_output "skip_reason" "$SKIP_REASON"
