#!/bin/sh
set -eu

SECTION=mrtt0
SECTIONS="mrtt0 mrtt1 qwdtt0"
CFG='mrtt0.proto=mrtt
mrtt0.mode=wireguard
mrtt0.peer_host=server.example
mrtt0.password=secret
mrtt0.server_access=bound-token
mrtt0.auth_mode=server
mrtt0.device_id=router-one
mrtt0.hash=vkteams
mrtt0.peer_port=56000
mrtt0.listen_port=9000
mrtt1.proto=mrtt
mrtt1.mode=wireguard
mrtt1.peer_host=server.example
mrtt1.password=secret
mrtt1.device_id=router-two
mrtt1.listen_port=9001
qwdtt0.proto=qwdtt
qwdtt0.device_id=router-three
qwdtt0.listen_port=9000
'

cfg() { printf '%s\n' "$CFG" | sed -n "s/^$1\\.$2=//p" | head -n 1; }
set_cfg() {
	CFG=$(printf '%s\n' "$CFG" | sed "/^$1=/d")
	CFG="$CFG
$1=$2"; }
config_load() { :; }
config_get() {
	eval "$1=\"\$(cfg \"\$2\" \"\$3\")\""
	eval "[ -n \"\$$1\" ] || $1=\${4:-}"
}
config_get_bool() { config_get "$@"; }
config_foreach() {
	local fn="$1" section
	shift 2
	for section in $SECTIONS; do
		"$fn" "$section" "$@"
	done
}
json_get_vars() {
	local name
	for name in "$@"; do
		eval "$name=\"\$(cfg \"\$SECTION\" \"\$name\")\""
	done
}
json_get_values() { eval "$1=\"\$(cfg \"\$SECTION\" \"\$2\")\""; }
logger() { :; }
uci() {
	[ "${1:-}" = -q ] && shift
	case "${1:-}" in
	get)
		case "$2" in
		'system.@system[0].zonename') echo UTC ;;
		network.*.proto) section=${2#network.}; cfg "${section%.proto}" proto ;;
		network.*.mode) section=${2#network.}; cfg "${section%.mode}" mode ;;
		*) return 1 ;;
		esac ;;
	esac
}
proto_config_add_string() { :; }
proto_config_add_int() { :; }
proto_config_add_boolean() { :; }
proto_config_add_array() { :; }
proto_export() { printf 'export: %s\n' "$1"; }
proto_notify_error() { printf 'refused: %s\n' "$2"; }
proto_block_restart() { :; }
proto_run_command() { shift; printf 'run: %s\n' "$*"; }
proto_kill_command() { printf 'killed: %s\n' "$1"; }
proto_kill_command() { :; }

INCLUDE_ONLY=1
MRTT_RUN_DIR=$(mktemp -d)
trap 'rm -rf "$MRTT_RUN_DIR"' EXIT
export MRTT_RUN_DIR
. ./mrtt-client/files/mrtt.sh

relay_device() { printf 'device: %s\n' "$1"; }
drop_device() { printf 'dropped: %s\n' "$1"; }

fail() {
	echo "$*" >&2
	exit 1
}

got=$(proto_mrtt_setup mrtt0)
case "$got" in
	*"export: MRTT_NETIFD=1"*"export: MRTT_PASSWORD=secret"*"export: MRTT_SERVER_ACCESS=bound-token"*) ;;
	*) fail "MRTT-specific runtime marker or credentials were not exported: $got" ;;
esac
case "$got" in
	*"device: mrtt0"*"run: /usr/bin/mrtt-client -netifd -mode vpn -listen 127.0.0.2:9000 -peer server.example:56000"*) ;;
	*) fail "WireGuard setup did not create the isolated endpoint: $got" ;;
esac
case "$got" in *"-vk-auth server"*) ;; *) fail "server-linked account mode was not passed to the client: $got" ;; esac

set_cfg mrtt0.auth_mode ''
got=$(proto_mrtt_setup mrtt0)
case "$got" in *"-vk-auth server"*) ;; *) fail "legacy link binding did not default to server account mode: $got" ;; esac
set_cfg mrtt0.auth_mode server

# A qWDTT relay may use the same port because it binds 127.0.0.1, not MRTT's
# 127.0.0.2.
case "$got" in *"refused: DUPLICATE_LISTEN_PORT"*) fail "qWDTT's independent local port blocked MRTT" ;; esac

SECTION=mrtt1
got=$(proto_mrtt_setup mrtt1)
case "$got" in
	*"run: /usr/bin/mrtt-client -netifd -mode vpn -listen 127.0.0.2:9001"*) ;;
	*) fail "a second MRTT service did not receive its own relay port: $got" ;;
esac
SECTION=mrtt0

set_cfg mrtt0.auth_mode teams
got=$(proto_mrtt_setup mrtt0)
case "$got" in *"-vk-auth teams"*) ;; *) fail "VK Teams mode was not passed to the client: $got" ;; esac
set_cfg mrtt0.auth_mode server

set_cfg mrtt0.server_access ''
got=$(proto_mrtt_setup mrtt0 || true)
case "$got" in *"refused: MISSING_SERVER_ACCESS"*) ;; *) fail "server mode without link binding was not refused: $got" ;; esac
set_cfg mrtt0.server_access bound-token

set_cfg mrtt0.mode rawtun
set_cfg mrtt0.peer_port 56003
set_cfg mrtt0.ip4table 51820
got=$(proto_mrtt_setup mrtt0)
case "$got" in
	*"run: /usr/bin/mrtt-client -netifd -mode rawtun -tun-name mrtt0 -peer server.example:56003"*) ;;
	*) fail "raw mode did not start the client on the raw listener: $got" ;;
esac
case "$got" in
	*"device: mrtt0"*|*"-listen"*) fail "raw mode created a relay placeholder or local relay: $got" ;;
esac

set_cfg mrtt0.peer_port ''
got=$(proto_mrtt_setup mrtt0 || true)
case "$got" in *"refused: MISSING_RAW_PORT"*) ;; *) fail "raw mode without an explicit listener port was not refused: $got" ;; esac
set_cfg mrtt0.peer_port 56003

set_cfg mrtt0.ip4table ''
got=$(proto_mrtt_setup mrtt0 || true)
case "$got" in *"refused: MISSING_IP4TABLE"*) ;; *) fail "raw mode without an isolated routing table was not refused: $got" ;; esac
set_cfg mrtt0.ip4table 51820

set_cfg mrtt0.peer_port 70000
got=$(proto_mrtt_setup mrtt0 || true)
case "$got" in *"refused: INVALID_PEER_PORT"*) ;; *) fail "raw mode with an invalid listener port was not refused: $got" ;; esac
set_cfg mrtt0.peer_port 56000
set_cfg mrtt0.mode wireguard

set_cfg mrtt0.mode rawtun
got=$(proto_mrtt_teardown mrtt0)
case "$got" in *"dropped: mrtt0"*) fail "raw TUN was dropped during client restart: $got" ;; esac
set_cfg mrtt0.mode wireguard
got=$(proto_mrtt_teardown mrtt0)
case "$got" in *"dropped: mrtt0"*) ;; *) fail "switching away from raw mode did not drop its TUN: $got" ;; esac

set_cfg mrtt0.device_id router-three
got=$(proto_mrtt_setup mrtt0 || true)
case "$got" in *"refused: DUPLICATE_SERVICE_ID"*) ;; *) fail "service identifier shared with qWDTT was not refused: $got" ;; esac
set_cfg mrtt0.device_id router-one

set_cfg mrtt0.listen_port 9001
got=$(proto_mrtt_setup mrtt0 || true)
case "$got" in *"refused: DUPLICATE_LISTEN_PORT"*) ;; *) fail "duplicate MRTT relay port was not refused: $got" ;; esac
set_cfg mrtt0.listen_port 9000

set_cfg mrtt0.device_id router-two
got=$(proto_mrtt_setup mrtt0 || true)
case "$got" in *"refused: DUPLICATE_SERVICE_ID"*) ;; *) fail "duplicate MRTT service identifier was not refused: $got" ;; esac

echo "mrtt.sh: ok"
