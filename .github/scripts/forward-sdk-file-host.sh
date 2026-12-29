#!/bin/sh
set -eu

action_dir="${1:?SDK action directory is required}"
file_host="${2:?SDK download host is required}"
action_file="$action_dir/action.yml"
[ -f "$action_file" ] || {
	echo "OpenWrt SDK action metadata not found: $action_file" >&2
	exit 1
}

case "$file_host" in
	https://*) ;;
	*) echo "SDK download host must use HTTPS" >&2; exit 1 ;;
esac

if ! grep -Fq -- "--env FILE_HOST=$file_host" "$action_file"; then
	if grep -Fq -- '--env FILE_HOST=' "$action_file"; then
		echo "SDK action already defines a different FILE_HOST" >&2
		exit 1
	fi

	tmp="$action_file.tmp"
	awk -v host="$file_host" '
		index($0, "--env BUILD \\") {
			print
			printf "          --env FILE_HOST=%s \\\n", host
			inserted = 1
			next
		}
		{ print }
		END { if (!inserted) exit 1 }
	' "$action_file" >"$tmp" || {
		rm -f "$tmp"
		echo "SDK action metadata has an unexpected docker-run environment list" >&2
		exit 1
	}
	mv "$tmp" "$action_file"
fi

grep -Fq -- "--env FILE_HOST=$file_host" "$action_file" || {
	echo "could not set FILE_HOST for the OpenWrt SDK container" >&2
	exit 1
}
