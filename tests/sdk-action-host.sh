#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/action"
cat >"$tmp/action/action.yml" <<'EOF'
run: |
  docker run --rm \
    --env BUILD \
    --env BUILD_LOG \
    sdk
EOF

sh "$root/.github/scripts/forward-sdk-file-host.sh" \
	"$tmp/action" https://downloads.cdn.openwrt.org
sh "$root/.github/scripts/forward-sdk-file-host.sh" \
	"$tmp/action" https://downloads.cdn.openwrt.org

count=$(grep -Fc -- '--env FILE_HOST=https://downloads.cdn.openwrt.org' \
	"$tmp/action/action.yml")
[ "$count" -eq 1 ] || {
	echo "expected exactly one SDK FILE_HOST override" >&2
	exit 1
}

echo "SDK download host override: ok"
