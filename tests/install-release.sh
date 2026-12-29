#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

die() {
	echo "$*" >&2
	exit 1
}

awk '
	/^verify_release_asset\(\)/ { in_release=1 }
	/^install_from_release\(\)/ { in_release=0 }
	in_release
' "$root/install.sh" >"$tmp/release-functions.sh"
. "$tmp/release-functions.sh"

RELEASE_VERSION=1.5.2
RELEASE_ARCH=aarch64_cortex-a53
RELEASE_TAG=v1.5.2
RELEASE_SIGNING_KEY_URL=https://example.invalid/qwdtt-usign.pub
RELEASES_ASSETS_API=https://api.github.com/repos/frggmoe/qwdtt-openwrt/releases/assets
RELEASE_DIR="$tmp/packages"
mkdir -p "$RELEASE_DIR"
RELEASE_CHECKSUMS="$tmp/SHA256SUMS"
RELEASE_ASSET_NAMES=$(cat <<'EOF'
qwdtt-client_1.5.2-r1_aarch64_cortex-a53.ipk
qwdtt-client_1.5.2-r1_mipsel_24kc.ipk
luci-proto-qwdtt_1.5.2-r1_all.ipk
mrtt-client-1.5.2-r1-aarch64_cortex-a53.apk
luci-app-mrtt-1.5.2-r1.apk
SHA256SUMS.sig
EOF
)
RELEASE_ASSET_IDS=$(cat <<'EOF'
101
102
103
104
105
106
EOF
)

fetch_release_asset() {
	release_asset_id "$1" >/dev/null 2>&1 || return 1
	printf 'synthetic package\n' >"$2"
}

fetch() {
	printf 'synthetic public key\n' >"$2"
}

usign() {
	[ "${USIGN_FAIL:-0}" != 1 ] &&
		[ "$1" = -V ] &&
		[ "$2" = -m ] && [ "$3" = "$RELEASE_CHECKSUMS" ] &&
		[ "$4" = -p ] && [ "$5" = "$RELEASE_DIR/qwdtt-usign.pub" ] &&
		[ "$6" = -x ] && [ "$7" = "$RELEASE_DIR/SHA256SUMS.sig" ] &&
		[ -s "$3" ] && [ -s "$5" ] && [ -s "$7" ]
}

hash=$(printf 'synthetic package\n' | sha256sum | awk '{ print $1 }')
for asset in $RELEASE_ASSET_NAMES; do
	printf '%s  %s\n' "$hash" "$asset" >>"$RELEASE_CHECKSUMS"
done

verify_release_signature
USIGN_FAIL=1
if (verify_release_signature) >/dev/null 2>&1; then
	die "accepted an invalid release checksum-manifest signature"
fi
USIGN_FAIL=0
saved_assets=$RELEASE_ASSET_NAMES
RELEASE_ASSET_NAMES=$(printf '%s\n' "$saved_assets" | sed '/^SHA256SUMS.sig$/d')
if (verify_release_signature) >/dev/null 2>&1; then
	die "accepted a release without a checksum-manifest signature"
fi
RELEASE_ASSET_NAMES=$saved_assets

assert_asset() {
	local actual
	actual=$(release_asset_path "$1" "$2" "$3") ||
		die "could not select $4"
	[ "${actual##*/}" = "$4" ] || die "selected ${actual##*/}, expected $4"
}

[ "$(release_asset_id luci-app-mrtt-1.5.2-r1.apk)" = 105 ] ||
	die "resolved the wrong GitHub API asset ID"
if release_asset_id missing >/dev/null 2>&1; then
	die "resolved an ID for an asset that does not exist"
fi

assert_asset qwdtt-client arch ipk qwdtt-client_1.5.2-r1_aarch64_cortex-a53.ipk
assert_asset luci-proto-qwdtt noarch ipk luci-proto-qwdtt_1.5.2-r1_all.ipk
assert_asset mrtt-client arch apk mrtt-client-1.5.2-r1-aarch64_cortex-a53.apk
assert_asset luci-app-mrtt noarch apk luci-app-mrtt-1.5.2-r1.apk

RELEASE_ARCH=mipsel_24kc
assert_asset qwdtt-client arch ipk qwdtt-client_1.5.2-r1_mipsel_24kc.ipk
RELEASE_ARCH=arm_cortex-a7
if release_asset_path qwdtt-client arch ipk >/dev/null 2>&1; then
	die "selected a package for an unsupported architecture"
fi

RELEASE_ARCH=aarch64_cortex-a53
cp "$RELEASE_CHECKSUMS" "$tmp/SHA256SUMS.valid"
grep -v -F '  qwdtt-client_1.5.2-r1_aarch64_cortex-a53.ipk' \
	"$tmp/SHA256SUMS.valid" >"$RELEASE_CHECKSUMS"
if (release_asset_path qwdtt-client arch ipk) >/dev/null 2>&1; then
	die "accepted a package with a missing checksum"
fi

printf '%064d  %s\n' 0 qwdtt-client_1.5.2-r1_aarch64_cortex-a53.ipk >"$RELEASE_CHECKSUMS"
if (release_asset_path qwdtt-client arch ipk) >/dev/null 2>&1; then
	die "accepted a package with an incorrect checksum"
fi

echo "GitHub release installer selection, signature and checksum tests: ok"
