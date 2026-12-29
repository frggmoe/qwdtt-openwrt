#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
#
# One-command installer for qWDTT and MRTT on OpenWrt.
#
#   sh <(wget -O - https://raw.githubusercontent.com/frggmoe/qwdtt-openwrt/main/install.sh)
#
# It adds the signed feed and its trust key, then installs the qWDTT and MRTT
# clients and LuCI pages. Both package managers are served: 25.12
# and later read an apk index, 24.10 an opkg one, from separate paths under
# the same site.
#
# It configures nothing and starts nothing: the peer, password and call hashes
# are secrets the operator supplies afterwards, over LuCI or UCI.

set -eu

REPO_OWNER=frggmoe
REPO_NAME=qwdtt-openwrt
REPO_URL="https://github.com/$REPO_OWNER/$REPO_NAME"
FEED_BASE="https://${REPO_OWNER}.github.io/${REPO_NAME}"
RELEASES_URL="$REPO_URL/releases/latest"
RELEASES_API="https://api.github.com/repos/$REPO_OWNER/$REPO_NAME/releases/latest"
RELEASES_ASSETS_API="https://api.github.com/repos/$REPO_OWNER/$REPO_NAME/releases/assets"
RELEASE_SIGNING_KEY_URL="https://raw.githubusercontent.com/$REPO_OWNER/$REPO_NAME/main/keys/qwdtt-usign.pub"
# The 25.12 and 24.10 in the feed URLs below are the release series
# .github/openwrt-targets.json builds for; a new one has to be added in both.

# A file of our own rather than a line appended to customfeeds: re-running is
# then a write instead of a duplicate, and removing us is a single rm.
APK_KEY_DEST=/etc/apk/keys/qwdtt.pem
APK_FEED_LIST=/etc/apk/repositories.d/qwdtt.list
OPKG_FEED_CONF=/etc/opkg/qwdtt.conf

CORE_PKGS="qwdtt-client luci-proto-qwdtt mrtt-client luci-app-mrtt"
I18N_PKGS="luci-i18n-qwdtt-ru luci-i18n-mrtt-ru"

WANT_I18N=1

msg()  { printf '\033[1;32m[qwdtt]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[qwdtt]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[qwdtt]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
	cat <<EOF
Usage: install.sh [-en] [-b URL] [-h]

  -en       do not install Russian LuCI translations ($I18N_PKGS)
  -b URL    override the feed base URL (for testing against a sandbox feed)
  -h        show this help

If the signed feed is unavailable, packages are installed from:
  $RELEASES_URL

Run as root on the router:
  sh <(wget -O - https://raw.githubusercontent.com/$REPO_OWNER/$REPO_NAME/main/install.sh)

Flags go after it:
  sh <(wget -O - .../install.sh) -en
EOF
	exit 0
}

while [ $# -gt 0 ]; do
	case "$1" in
	# -e is the earlier spelling, still in older instructions.
	-en|-e) WANT_I18N=0 ;;
	-b) [ $# -ge 2 ] || die "-b needs a URL"; FEED_BASE=$2; shift ;;
	-h) usage ;;
	*) warn "unknown option $1"; usage ;;
	esac
	shift
done

[ "$(id -u)" = 0 ] || die "run this as root."

fetch() { # fetch URL DEST
	if command -v wget >/dev/null 2>&1; then
		wget -qO "$2" "$1"
	elif command -v curl >/dev/null 2>&1; then
		curl -fsSL -o "$2" "$1"
	else
		die "neither wget nor curl is available."
	fi
}

verify_release_asset() {
	local path="$1" name record

	name=${path##*/}
	record=$(awk -v name="$name" \
		'$2 == name || (substr($2, 1, 1) == "*" && substr($2, 2) == name) { print; exit }' \
		"$RELEASE_CHECKSUMS")
	[ -n "$record" ] || die "release checksum missing for $name"
	printf '%s\n' "$record" >"$RELEASE_DIR/checksum"
	(cd "$RELEASE_DIR" && sha256sum -c checksum >/dev/null) ||
		die "release checksum failed for $name"
}

verify_release_signature() {
	local signature="$RELEASE_DIR/SHA256SUMS.sig" public_key="$RELEASE_DIR/qwdtt-usign.pub"

	command -v usign >/dev/null 2>&1 ||
		die "usign is required to verify the GitHub release signature"
	fetch "$RELEASE_SIGNING_KEY_URL" "$public_key" ||
		die "cannot download the GitHub release verification key"
	fetch_release_asset SHA256SUMS.sig "$signature" ||
		die "GitHub release has no checksum-manifest signature"
	usign -V -m "$RELEASE_CHECKSUMS" -p "$public_key" -x "$signature" >/dev/null 2>&1 ||
		die "GitHub release checksum-manifest signature is invalid"
}

release_asset_id() {
	local name="$1" candidate id index

	index=1
	while IFS= read -r candidate; do
		if [ "$candidate" = "$name" ]; then
			id=$(printf '%s\n' "$RELEASE_ASSET_IDS" | sed -n "${index}p")
			case "$id" in
			''|*[!0-9]*) return 1 ;;
			esac
			printf '%s\n' "$id"
			return 0
		fi
		index=$((index + 1))
	done <<EOF
$RELEASE_ASSET_NAMES
EOF
	return 1
}

fetch_release_asset() {
	local name="$1" dest="$2" id url

	id=$(release_asset_id "$name") || return 1
	url="$RELEASES_ASSETS_API/$id"
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL -H 'Accept: application/octet-stream' -o "$dest" "$url"
	elif command -v wget >/dev/null 2>&1; then
		wget --header='Accept: application/octet-stream' -O "$dest" "$url"
	else
		die "neither wget nor curl is available."
	fi
}

release_asset_path() {
	local package="$1" kind="$2" format="$3" candidate asset path

	asset=
	while IFS= read -r candidate; do
		if [ "$format" = ipk ]; then
			if [ "$kind" = arch ]; then
				case "$candidate" in
				"$package"_"$RELEASE_VERSION"-r*_"$RELEASE_ARCH".ipk|\
				"$package"_"$RELEASE_VERSION"-[0-9]*_"$RELEASE_ARCH".ipk)
					asset=$candidate ;;
				esac
			else
				case "$candidate" in
				"$package"_"$RELEASE_VERSION"-r*_all.ipk|\
				"$package"_"$RELEASE_VERSION"-[0-9]*_all.ipk)
					asset=$candidate ;;
				esac
			fi
		elif [ "$kind" = arch ]; then
			case "$candidate" in
			"$package"-"$RELEASE_VERSION"-r*-"$RELEASE_ARCH".apk|\
			"$package"-"$RELEASE_VERSION"-[0-9]*-"$RELEASE_ARCH".apk)
				asset=$candidate ;;
			esac
		else
			case "$candidate" in
			"$package"-"$RELEASE_VERSION"-r*.apk|\
			"$package"-"$RELEASE_VERSION"-[0-9]*.apk)
				asset=$candidate ;;
			esac
		fi
	done <<EOF
$RELEASE_ASSET_NAMES
EOF
	[ -n "$asset" ] || return 1

	path="$RELEASE_DIR/$asset"
	fetch_release_asset "$asset" "$path" || return 1
	verify_release_asset "$path"
	printf '%s\n' "$path"
}

install_from_release() {
	local format="$1" arch="$2" package path

	command -v jsonfilter >/dev/null 2>&1 ||
		die "jsonfilter is required to read GitHub release metadata"
	command -v sha256sum >/dev/null 2>&1 ||
		die "sha256sum is required to verify GitHub release packages"

	RELEASE_ARCH=$arch
	RELEASE_DIR=$(mktemp -d /tmp/qwdtt-release.XXXXXX) ||
		die "cannot create a temporary directory for release packages"
	trap 'rm -rf "${RELEASE_DIR:?}"' EXIT HUP INT TERM
	RELEASE_JSON="$RELEASE_DIR/latest.json"
	RELEASE_CHECKSUMS="$RELEASE_DIR/SHA256SUMS"

	msg "signed feed unavailable; checking GitHub release: $RELEASES_URL"
	fetch "$RELEASES_API" "$RELEASE_JSON" ||
		die "cannot fetch GitHub release metadata: $RELEASES_URL"
	RELEASE_TAG=$(jsonfilter -i "$RELEASE_JSON" -e '@.tag_name' 2>/dev/null || true)
	case "$RELEASE_TAG" in
		v[0-9]* ) RELEASE_VERSION=${RELEASE_TAG#v} ;;
		*) die "GitHub repository has no published release" ;;
	esac
	case "$RELEASE_TAG" in
		*[!A-Za-z0-9._+-]* ) die "invalid GitHub release tag: $RELEASE_TAG" ;;
	esac
	RELEASE_ASSET_NAMES=$(jsonfilter -i "$RELEASE_JSON" -e '@.assets[*].name' 2>/dev/null || true)
	[ -n "$RELEASE_ASSET_NAMES" ] || die "GitHub release $RELEASE_TAG has no package assets"
	RELEASE_ASSET_IDS=$(jsonfilter -i "$RELEASE_JSON" -e '@.assets[*].id' 2>/dev/null || true)
	[ -n "$RELEASE_ASSET_IDS" ] || die "GitHub release $RELEASE_TAG has no downloadable assets"
	fetch_release_asset SHA256SUMS "$RELEASE_CHECKSUMS" ||
		die "cannot download checksum manifest from GitHub release $RELEASE_TAG"
	verify_release_signature

	set --
	for package in qwdtt-client mrtt-client; do
		path=$(release_asset_path "$package" arch "$format") ||
			die "$package for $arch is missing from GitHub release $RELEASE_TAG"
		set -- "$@" "$path"
	done
	for package in luci-proto-qwdtt luci-app-mrtt; do
		path=$(release_asset_path "$package" noarch "$format") ||
			die "$package is missing from GitHub release $RELEASE_TAG"
		set -- "$@" "$path"
	done
	if [ "$WANT_I18N" = 1 ]; then
		for package in luci-i18n-qwdtt-ru luci-i18n-mrtt-ru; do
			if path=$(release_asset_path "$package" noarch "$format"); then
				set -- "$@" "$path"
			else
				warn "translation package $package is missing; skipping"
			fi
		done
	fi

	case "$format" in
	apk)
		apk update || warn "apk update could not read every feed; carrying on"
		# The signed checksum manifest authenticates release assets. APK files
		# themselves are only signed as part of the native APK feed.
		apk add --upgrade --allow-untrusted "$@"
		;;
	ipk)
		opkg update || warn "opkg update could not read every feed; carrying on"
		opkg install "$@"
		;;
	esac

	rm -rf "${RELEASE_DIR:?}"
	trap - EXIT HUP INT TERM
	msg "installed packages from GitHub release $RELEASE_TAG"
	post_install_hint
}

# The router's package architecture, e.g. aarch64_cortex-a53. Not from
# `apk --print-arch`: that prints apk's CPU family, e.g. mipsel for mipsel_24kc.
detect_pkgarch() {
	arch=$(sed -n "s/^DISTRIB_ARCH='\(.*\)'/\1/p" /etc/openwrt_release 2>/dev/null || true)
	if [ -z "$arch" ] && command -v opkg >/dev/null 2>&1; then
		arch=$(opkg print-architecture 2>/dev/null |
			awk 'BEGIN{m=0}{if($3>m){m=$3;a=$2}}END{print a}' || true)
	fi
	[ -n "$arch" ] || arch=$(uname -m)
	printf '%s\n' "$arch"
}

install_via_feed() {
	arch=$(detect_pkgarch)
	[ -n "$arch" ] || die "could not determine the package architecture."

	key_url="$FEED_BASE/qwdtt.pem"
	feed_url="$FEED_BASE/releases/25.12/$arch/packages.adb"

	msg "architecture: $arch"

	# The key has to be in place before `apk update`, so the feed's signed index
	# verifies and the packages install trusted (no --allow-untrusted).
	msg "trust key:    $key_url"
	mkdir -p /etc/apk/keys /etc/apk/repositories.d
	if ! fetch "$key_url" "$APK_KEY_DEST"; then
		warn "signed feed is unavailable; installing from GitHub release instead"
		rm -f "$APK_KEY_DEST"
		install_from_release apk "$arch"
		return
	fi
	if ! grep -q "BEGIN PUBLIC KEY" "$APK_KEY_DEST" 2>/dev/null; then
		warn "signed feed trust key is invalid; installing from GitHub release instead"
		rm -f "$APK_KEY_DEST"
		install_from_release apk "$arch"
		return
	fi

	msg "feed:         $feed_url"
	if ! fetch "$feed_url" /dev/null; then
		warn "signed feed is unavailable; installing from GitHub release instead"
		install_from_release apk "$arch"
		return
	fi
	printf '%s\n' "$feed_url" >"$APK_FEED_LIST"

	msg "apk update"
	# It fails if any feed does, and ours was checked just above.
	apk update || warn "apk update could not read every feed; carrying on"

	# --upgrade, because `apk add` is a no-op on a package that is already
	# installed: without it, re-running this to pick up a new release leaves
	# the old version in place and says nothing.
	msg "installing: $CORE_PKGS"
	# shellcheck disable=SC2086
	if ! apk add --upgrade $CORE_PKGS; then
		warn "packages are unavailable from the signed feed; installing from GitHub release instead"
		install_from_release apk "$arch"
		return
	fi

	if [ "$WANT_I18N" = 1 ]; then
		for package in $I18N_PKGS; do
			apk add --upgrade "$package" ||
				warn "could not install $package (translation only; skipping)"
		done
	fi

	msg "done."
	post_install_hint
}

install_via_opkg() {
	arch=$(detect_pkgarch)
	[ -n "$arch" ] || die "could not determine the package architecture."

	key_url="$FEED_BASE/qwdtt-usign.pub"
	feed_url="$FEED_BASE/releases/24.10/$arch"

	msg "architecture: $arch"

	if ! command -v usign >/dev/null 2>&1; then
		warn "usign is unavailable; installing from GitHub release instead"
		install_from_release ipk "$arch"
		return
	fi

	msg "trust key:    $key_url"
	mkdir -p /etc/opkg/keys
	# mktemp, not a fixed /tmp name: the installer runs as root, and a
	# predictable path a local user can pre-create lets them swap the key
	# before usign reads it and it is moved into the trusted directory.
	keyfile=$(mktemp) || die "could not create a temporary file for the trust key"
	if ! fetch "$key_url" "$keyfile"; then
		warn "signed feed is unavailable; installing from GitHub release instead"
		rm -f "$keyfile"
		install_from_release ipk "$arch"
		return
	fi

	# The file name under /etc/opkg/keys has to be the key's own id: opkg reads
	# the signer id out of the signature and looks for a file of that name.
	keyid=$(usign -F -p "$keyfile" 2>/dev/null || true)
	if ! echo "$keyid" | grep -qx '[0-9a-f]\{16\}'; then
		warn "signed feed trust key is invalid; installing from GitHub release instead"
		rm -f "$keyfile"
		install_from_release ipk "$arch"
		return
	fi
	mv "$keyfile" "/etc/opkg/keys/$keyid"
	msg "key id:       $keyid"

	msg "feed:         $feed_url"
	if ! fetch "$feed_url/Packages.gz" /dev/null; then
		warn "signed feed is unavailable; installing from GitHub release instead"
		install_from_release ipk "$arch"
		return
	fi
	printf 'src/gz qwdtt %s\n' "$feed_url" >"$OPKG_FEED_CONF"

	msg "opkg update"
	# It fails if any feed does, and ours was checked just above.
	opkg update || warn "opkg update could not read every feed; carrying on"

	msg "installing: $CORE_PKGS"
	# shellcheck disable=SC2086
	if ! opkg install $CORE_PKGS; then
		warn "packages are unavailable from the signed feed; installing from GitHub release instead"
		install_from_release ipk "$arch"
		return
	fi
	# `opkg install` is a no-op on a package that is already installed, so
	# without this a re-run to pick up a new release leaves the old version
	# in place. It runs second because `opkg upgrade` needs them installed.
	# shellcheck disable=SC2086
	opkg upgrade $CORE_PKGS

	if [ "$WANT_I18N" = 1 ]; then
		for package in $I18N_PKGS; do
			opkg install "$package" ||
				warn "could not install $package (translation only; skipping)"
			opkg upgrade "$package" ||
				warn "could not upgrade $package (translation only; skipping)"
		done
	fi

	msg "done."
	post_install_hint
}

post_install_hint() {
	cat <<'EOF'

Next steps
  qWDTT: add the tunnel. It is an interface now, so in LuCI it is
     Network -> Interfaces -> Add new interface, protocol qWDTT. Over UCI:

       uci set network.qwdtt0=interface
       uci set network.qwdtt0.proto='qwdtt'
       uci set network.qwdtt0.ip4table='51820'
       uci set network.qwdtt0.peer_host='SERVER_IP'
       uci set network.qwdtt0.peer_port='56003'
       uci set network.qwdtt0.device_id='DEVICE_ID'
       uci set network.qwdtt0.password='CONNECTION_PASSWORD'

  For MRTT, open Applications -> Services -> MRTT, add a service, choose
  WireGuard or Raw-IP, then import its mrtt:// link. Raw-IP needs the server's
  separate -listen-raw UDP listener and its exact port. MRTT uses a separate
  client package and firewall namespace so it can coexist with qWDTT.

  To send qWDTT LAN traffic into its RAW tunnel:

       uci set network.qwdtt0_rule=rule
       uci set network.qwdtt0_rule.in='lan'
       uci set network.qwdtt0_rule.lookup='51820'
       uci set network.qwdtt0_rule.priority='9999'
       uci commit network
       ifup qwdtt0

  A second tunnel is another interface, with its own ip4table and its own
  rule saying which traffic it carries.

  The password is a secret -- do not publish or share it.
EOF
}

if command -v apk >/dev/null 2>&1; then
	install_via_feed
elif command -v opkg >/dev/null 2>&1; then
	install_via_opkg
else
	die "no supported package manager (apk/opkg) found."
fi
