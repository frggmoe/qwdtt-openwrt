#!/bin/sh
# The netifd protocol handler for MRTT. netifd owns the interface and
# supervises the client; a raw tunnel reports its address through
# /lib/netifd/mrtt-up.sh once the server has assigned one.

[ -n "$INCLUDE_ONLY" ] || {
	. /lib/functions.sh
	. ../netifd-proto.sh
	init_proto "$@"
}

CLIENT=/usr/bin/mrtt-client

# Where the client and the up-script leave a tunnel's runtime state. On tmpfs,
# written when the client starts and removed when the protocol is torn down,
# so it says what is running where the configuration only says what should be.
# Overridable so the handler's tests can look somewhere writable.
MRTT_RUN_DIR="${MRTT_RUN_DIR:-/var/run/mrtt}"

# Which other tunnel interface already answers to this device_id, if any. The
# server takes two tunnels that share one for a single device and disconnects
# them in turn, so the symptom is a flapping link rather than a configuration
# error, and it is worth refusing up front.
#
# Written against globals because config_foreach takes no context and netifd
# brings interfaces up one at a time - there is no moment at which one run of
# this script sees them all, so each asks about itself.
MRTT_ID=
MRTT_SELF=
MRTT_OWNER=

mrtt_claim() {
	local section="$1" proto id disabled

	[ -z "$MRTT_OWNER" ] && [ "$section" != "$MRTT_SELF" ] || return 0
	config_get proto "$section" proto
	case "$proto" in mrtt|qwdtt) ;; *) return 0 ;; esac
	# A disabled tunnel never connects, so it cannot flap the server, so it
	# must not reserve its device_id against one that would.
	config_get_bool disabled "$section" disabled 0
	[ "$disabled" = 0 ] || return 0
	config_get id "$section" device_id
	[ "$id" = "$MRTT_ID" ] && MRTT_OWNER="$section"
	return 0
}

device_id_owner() {
	MRTT_SELF="$1"
	MRTT_ID="$2"
	MRTT_OWNER=

	config_foreach mrtt_claim interface
	echo "$MRTT_OWNER"
}

# The same question for the relay's local port. Two relays on one port do not
# collide - SO_REUSEADDR lets the second bind and the packets are split
# between them - so nothing downstream can detect it and the configuration is
# what has to be refused.
MRTT_PORT=

# Whether a tunnel still has state in the run directory. Written when its
# client starts and removed by teardown below, so it answers the question the
# configuration cannot: is this one running right now.
relay_running() {
	local f
	for f in "$MRTT_RUN_DIR/$1".*; do
		[ -e "$f" ] && return 0
	done
	return 1
}

mrtt_port_claim() {
	local section="$1" proto mode port disabled auto

	[ -z "$MRTT_OWNER" ] && [ "$section" != "$MRTT_SELF" ] || return 0
	config_get proto "$section" proto
	[ "$proto" = mrtt ] || return 0
	config_get mode "$section" mode wireguard
	[ "$mode" = wireguard ] || return 0
	# A tunnel the operator has parked holds no port, so whichever of the two
	# is started first claims it and the second is refused on its way up.
	# Parking it does not stop one that is already running, though, and a
	# relay that still holds the port while the configuration says it is
	# parked is the case worth catching: SO_REUSEADDR lets the second one
	# bind and the packets are split with nothing downstream to notice.
	config_get_bool disabled "$section" disabled 0
	config_get_bool auto "$section" auto 1
	if [ "$disabled" != 0 ] || [ "$auto" = 0 ]; then
		relay_running "$section" || return 0
	fi
	config_get port "$section" listen_port 9000
	[ "$port" = "$MRTT_PORT" ] && MRTT_OWNER="$section"
	return 0
}

listen_port_owner() {
	MRTT_SELF="$1"
	MRTT_PORT="$2"
	MRTT_OWNER=

	config_foreach mrtt_port_claim interface
	echo "$MRTT_OWNER"
}

# The device outlives the client on purpose - see TUNSETPERSIST in the client's
# raw_tun_native_linux.go - and netifd tears the protocol down and sets it up
# again every time the client exits. Deleting the device there would give the
# tunnel a new interface index on every reconnect, which is the one thing
# persistence exists to prevent, so it is left until the interface stops being
# an MRTT tunnel at all.
#
# tun_flags exists only on a TUN device, which is what keeps this from deleting
# an unrelated interface that happens to share the name.
drop_device() {
	[ -e "/sys/class/net/$1/tun_flags" ] || return 0
	ip link del "$1" 2>/dev/null
}

# What a wireguard-mode tunnel is reported up on.
#
# netifd refuses a protocol update that names no device when the interface has
# none of its own, so an interface with nothing to name cannot be reported up
# at all: it stays in setup for ever, and every page calls a relay that is
# working "connecting". Naming a device that already exists is worse than it
# sounds - with lo, firewall4 resolved the zone's network list to it and put
# loopback in a zone whose input policy is DROP, MTU mangling and all.
#
# So the interface gets a device of its own, carrying nothing. Named after the
# interface, like the TUN device of a RAW-IP tunnel, which is what keeps it
# inside the mrtt+ firewall zone instead of landing it somewhere unexpected.
#
# A TUN device with nothing attached to it rather than a dummy, which would be
# the obvious choice: dummy needs kmod-dummy, which an OpenWrt image does not
# carry by default, while kmod-tun is already required for the RAW-IP shape.
relay_device() {
	[ -e "/sys/class/net/$1" ] || ip tuntap add mode tun "$1" || return 1
	ip link set "$1" up
}

proto_mrtt_init_config() {
	no_device=1
	available=1

	proto_config_add_string  "mode"
	proto_config_add_string  "peer_host"
	proto_config_add_int     "peer_port"
	proto_config_add_int     "listen_port"
	proto_config_add_boolean "route_lan"
	proto_config_add_string  "password"
	proto_config_add_string  "auth_mode"
	proto_config_add_string  "server_access"
	proto_config_add_string  "device_id"
	proto_config_add_array   "hash"
	proto_config_add_int     "workers"
	proto_config_add_string  "go_dns"
	proto_config_add_string  "obfs"
	proto_config_add_string  "captcha_mode"
	proto_config_add_string  "vk_anon_path"
	proto_config_add_string  "vk_creds_file"
	proto_config_add_string  "config_file"
	proto_config_add_string  "vk_client_id"
	proto_config_add_string  "vk_client_secret"
	proto_config_add_string  "vk_cookie"
	proto_config_add_int     "rate_down"
	proto_config_add_int     "rate_up"
	proto_config_add_boolean "no_dtls"
	proto_config_add_boolean "turn_tcp"
}

# The local WireGuard endpoint differs from qWDTT's so both packages can
# coexist. Raw mode uses the server's separately configured raw listener.
MRTT_PEER_PORT_wireguard=56000

proto_mrtt_setup() {
	local config="$1"
	local mode peer_host peer_port listen_port password auth_mode server_access device_id workers go_dns obfs
	local captcha_mode vk_anon_path vk_creds_file vk_client_id vk_client_secret vk_cookie
	local config_file rate_down rate_up no_dtls turn_tcp hashes owner peer ip4table

	json_get_vars mode peer_host peer_port listen_port password device_id workers go_dns obfs \
		captcha_mode auth_mode vk_anon_path vk_creds_file vk_client_id vk_client_secret vk_cookie server_access \
		config_file rate_down rate_up no_dtls turn_tcp

	mode="${mode:-wireguard}"
	case "$mode" in
	wireguard|rawtun) ;;
	*)
		logger -t mrtt "network.$config.mode is invalid: $mode"
		proto_notify_error "$config" "INVALID_MODE"
		proto_block_restart "$config"
		return 1
		;;
	esac
	# The older UI wrote vk_auth=teams even when the client used server_access.
	# Keep the server binding as the default for those existing services.
	auth_mode="${auth_mode:-}"
	if [ -z "$auth_mode" ]; then
		[ -n "$server_access" ] && auth_mode=server || auth_mode=teams
	fi
	case "$auth_mode" in
	server)
		[ -n "$server_access" ] || {
			logger -t mrtt "network.$config.auth_mode=server requires server_access from an MRTT link"
			proto_notify_error "$config" "MISSING_SERVER_ACCESS"
			proto_block_restart "$config"
			return 1
		}
		;;
	teams) ;;
	*)
		logger -t mrtt "network.$config.auth_mode must be server or teams"
		proto_notify_error "$config" "INVALID_AUTH_MODE"
		proto_block_restart "$config"
		return 1
		;;
	esac
	# The client wants one comma-separated -vk value; the list arrives
	# space-separated and a VK hash contains no spaces.
	json_get_values hashes "hash"
	hashes=$(echo "$hashes" | tr -s ' ' ',' | sed -e 's/^,//' -e 's/,$//')

	[ -n "$peer_host" ] || {
		logger -t mrtt "network.$config.peer_host is not set"
		proto_notify_error "$config" "MISSING_PEER_HOST"
		proto_block_restart "$config"
		return 1
	}
	# A VK Teams guest creates its own call, so it needs no link; the client
	# replaces whatever -vk carries with its placeholder.
	[ -n "$hashes" ] || { [ "$auth_mode" = teams ] || [ -n "$server_access" ]; } || {
		logger -t mrtt "network.$config.hash is empty"
		proto_notify_error "$config" "MISSING_HASH"
		proto_block_restart "$config"
		return 1
	}
	[ -n "$hashes" ] || hashes=vkteams
	# Checked here rather than left to the client, which exits on a file it
	# cannot read or parse. netifd would start it again the instant it does,
	# which is the restart storm MISSING_PASSWORD below exists to prevent.
	[ -z "$config_file" ] || jsonfilter -i "$config_file" -e '@' >/dev/null 2>&1 || {
		logger -t mrtt "network.$config.config_file $config_file cannot be read as JSON"
		proto_notify_error "$config" "UNREADABLE_CONFIG_FILE"
		proto_block_restart "$config"
		return 1
	}
	# Every packet is sealed with a key derived from this, so the client has
	# nothing to do without it and exits - and netifd starts it again the
	# instant it does, with no backoff. Measured on a router: 349 starts in
	# thirty seconds, with the interface page showing nothing at all.
	[ -n "$password" ] ||
		{ [ -n "$config_file" ] && [ -n "$(jsonfilter -i "$config_file" -e '@.password' 2>/dev/null)" ]; } || {
		logger -t mrtt "network.$config.password is not set${config_file:+, nor in $config_file}"
		proto_notify_error "$config" "MISSING_PASSWORD"
		proto_block_restart "$config"
		return 1
	}
	# WireGuard gets a second, generated interface named ${config}_wg.
	if [ "$mode" = wireguard ] && [ ${#config} -gt 12 ]; then
		logger -t mrtt "network.$config: the name is too long for its WireGuard carrier"
		proto_notify_error "$config" "WG_CARRIER_NAME_TOO_LONG"
		proto_block_restart "$config"
		return 1
	fi
	if [ "$mode" = rawtun ] && [ ${#config} -gt 15 ]; then
		logger -t mrtt "network.$config: the name is longer than 15 characters, which cannot be a TUN device"
		proto_notify_error "$config" "NAME_TOO_LONG"
		proto_block_restart "$config"
		return 1
	fi

	# The LuCI manager generates and persists this internal identifier; it is
	# part of the server protocol, not an account or a user-entered device ID.
	[ -n "$device_id" ] || {
		logger -t mrtt "network.$config has no generated service identifier"
		proto_notify_error "$config" "MISSING_SERVICE_ID"
		proto_block_restart "$config"
		return 1
	}
	owner=$(device_id_owner "$config" "$device_id")
	[ -z "$owner" ] || {
		logger -t mrtt "network.$config: service identifier is already used by $owner"
		proto_notify_error "$config" "DUPLICATE_SERVICE_ID"
		proto_block_restart "$config"
		return 1
	}
	if [ "$mode" = wireguard ]; then
		owner=$(listen_port_owner "$config" "${listen_port:-9000}")
		[ -z "$owner" ] || {
			logger -t mrtt "network.$config: local port ${listen_port:-9000} is already used by $owner"
			proto_notify_error "$config" "DUPLICATE_LISTEN_PORT"
			proto_block_restart "$config"
			return 1
		}
		peer_port="${peer_port:-$MRTT_PEER_PORT_wireguard}"
	else
		case "$peer_port" in
		''|*[!0-9]*)
			logger -t mrtt "network.$config.peer_port must be set to the MRTT raw listener port"
			proto_notify_error "$config" "MISSING_RAW_PORT"
			proto_block_restart "$config"
			return 1
			;;
		esac
		[ "$peer_port" -ge 1 ] && [ "$peer_port" -le 65535 ] || {
			logger -t mrtt "network.$config.peer_port is outside 1-65535"
			proto_notify_error "$config" "INVALID_PEER_PORT"
			proto_block_restart "$config"
			return 1
		}
		config_load network
		config_get ip4table "$config" ip4table
		case "$ip4table" in
		''|main|0|254|*[!0-9]*)
			logger -t mrtt "network.$config: raw mode needs its own numeric ip4table, not the main table"
			proto_notify_error "$config" "MISSING_IP4TABLE"
			proto_block_restart "$config"
			return 1
			;;
		esac
	fi

	# INTERFACE is what the up-script reports against and what tags the
	# client's lines in the system log; netifd runs every protocol task under
	# its own name, so nothing else tells two tunnels apart.
	proto_export "INTERFACE=$config"
	proto_export "TZ=$(uci -q get system.@system[0].zonename)"
	proto_export "MRTT_NETIFD=1"
	# Secrets travel in the environment, not on the command line:
	# /proc/<pid>/cmdline is readable by every process on the router and
	# /proc/<pid>/environ by root alone. The password used to be in the
	# readable one, and in every `ps` an operator pasted into a bug report.
	#
	# This does not hide them completely, and config_file is the way out:
	# netifd hands the interface's own configuration to this script as an
	# argument and proto_export reaches ubus as one too, so anything kept in
	# /etc/config/network is readable for as long as the interface is coming
	# up. Only the path is, once the secrets live in the client's own file.
	[ -z "$password" ] || proto_export "MRTT_PASSWORD=$password"
	[ -z "$server_access" ] || proto_export "MRTT_SERVER_ACCESS=$server_access"
	[ -z "$vk_client_id" ] || proto_export "MRTT_VK_CLIENT_ID=$vk_client_id"
	[ -z "$vk_client_secret" ] || proto_export "MRTT_VK_CLIENT_SECRET=$vk_client_secret"
	[ -z "$vk_cookie" ] || [ "$auth_mode" = teams ] || proto_export "MRTT_VK_COOKIE=$vk_cookie"

	[ -n "$peer_port" ] || peer_port=$MRTT_PEER_PORT_wireguard
	peer_host=${peer_host#[}
	peer_host=${peer_host%]}
	case "$peer_host" in
	*:*) peer="[${peer_host}]:${peer_port}" ;;
	*) peer="${peer_host}:${peer_port}" ;;
	esac

	# Built with set -- rather than one expansion per option: a value that
	# happens to contain a space stays a single argument, and no shell ever
	# re-parses the password.
	set -- -netifd
	if [ "$mode" = wireguard ]; then
		set -- "$@" -mode vpn -listen "127.0.0.2:${listen_port:-9000}"
	else
		set -- "$@" -mode rawtun -tun-name "$config"
	fi
	set -- "$@" \
		-peer "$peer" \
		-vk "$hashes" \
		-device-id "$device_id" \
		-n "${workers:-9}" \
		-go-dns "${go_dns:-yandex}" \
		-obfs "${obfs:-audio}" \
		-captcha-mode "${captcha_mode:-auto}" \
		-vk-auth "$auth_mode" \
		-vk-anon-path "${vk_anon_path:-vkcalls}"
	[ -z "$vk_creds_file" ] || set -- "$@" -vk-creds-file "$vk_creds_file"
	# Not a "$config".* name, which teardown removes: the credentials live
	# about 8 hours and are worth keeping across an ifdown/ifup.
	if [ "$auth_mode" = teams ]; then
		mkdir -p "$MRTT_RUN_DIR"
		set -- "$@" -teams-cache "$MRTT_RUN_DIR/teams-$config.json"
	fi
	[ -z "$config_file" ] || set -- "$@" -config "$config_file"
	[ -z "$rate_down" ] || set -- "$@" -rate-down "$rate_down"
	[ -z "$rate_up" ] || set -- "$@" -rate-up "$rate_up"
	# Only passed when on: Go's flag package reads a bare -notls as true.
	[ "$no_dtls" != 1 ] || set -- "$@" -notls
	[ "$turn_tcp" != 1 ] || set -- "$@" -turn-tcp

	# WireGuard has no address to wait for, so its client needs a placeholder
	# device before it can report the relay up. Raw mode creates the TUN itself
	# and reports its assigned address through mrtt-up.sh.
	if [ "$mode" = wireguard ]; then
		relay_device "$config" || {
			logger -t mrtt "network.$config: cannot create the placeholder device"
			proto_notify_error "$config" "NO_RELAY_DEVICE"
			return 1
		}
	fi

	proto_run_command "$config" "$CLIENT" "$@"

	# The client reports either the relay or the raw TUN up when ready.
}

proto_mrtt_teardown() {
	local config="$1"

	proto_kill_command "$config"
	# Keep a raw TUN across the client restart netifd performs on reconnect;
	# deleting it would change its interface index. A switch to WireGuard drops
	# the old TUN because the current UCI mode is no longer rawtun.
	[ "$(uci -q get "network.$config.mode")" = rawtun ] || drop_device "$config"
	# What the up-script and the client left for the status page to read. All
	# of it describes a tunnel that is gone: the counter baseline would be
	# subtracted from whatever took the device's name next, and the WireGuard
	# configuration the server issued holds a private key that has no reason
	# to outlive the tunnel it was issued to.
	#
	# Matched by the interface's own prefix rather than listed, because the
	# list was already a suffix out of date twice over by the time anyone
	# noticed.
	rm -f "$MRTT_RUN_DIR/$config".*
}

[ -n "$INCLUDE_ONLY" ] || add_protocol mrtt
