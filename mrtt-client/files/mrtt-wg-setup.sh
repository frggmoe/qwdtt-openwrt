#!/bin/sh

fail() {
	logger -t mrtt-wg "$*"
	echo "$*" >&2
	exit 1
}

[ -n "$INTERFACE" ] || fail "INTERFACE is unset"
[ ${#INTERFACE} -le 12 ] || fail "interface name is too long for its WireGuard carrier"

WG="${MRTT_RUN_DIR:-/var/run/mrtt}/$INTERFACE.wg"
[ -s "$WG" ] || fail "WireGuard config missing: $WG"

getval() {
	sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$WG" |
		head -n 1 | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'
}

PRIV=$(getval PrivateKey)
ADDR=$(getval Address)
PUB=$(getval PublicKey)
PSK=$(getval PresharedKey)
ALLOWED=$(getval AllowedIPs)
MTU=$(getval MTU)
KEEPALIVE=$(getval PersistentKeepalive)
[ -n "$PRIV" ] && [ -n "$ADDR" ] && [ -n "$PUB" ] ||
	fail "WireGuard config is missing a private key, address or peer public key"

SNAT_IP=
for address in $(printf '%s' "$ADDR" | tr ',' ' '); do
	candidate=${address%%/*}
	case "$candidate" in *:*) continue ;; esac
	SNAT_IP=$candidate
	break
done
[ -n "$SNAT_IP" ] || fail "WireGuard config has no IPv4 address for LAN source NAT"

LP=$(uci -q get "network.$INTERFACE.listen_port" || echo 9000)
case "$LP" in ''|*[!0-9]*) fail "invalid local WireGuard relay port: $LP" ;; esac
[ "$LP" -ge 1 ] && [ "$LP" -le 65535 ] || fail "invalid local WireGuard relay port: $LP"
case "$MTU" in '' ) MTU=1280 ;; *[!0-9]*) fail "invalid WireGuard MTU: $MTU" ;; esac
case "$KEEPALIVE" in '' ) KEEPALIVE=25 ;; *[!0-9]*) fail "invalid WireGuard keepalive: $KEEPALIVE" ;; esac
ALLOWED=${ALLOWED:-0.0.0.0/0}
ROUTE_LAN=$(uci -q get "network.$INTERFACE.route_lan" || true)
ROUTE_LAN=${ROUTE_LAN:-1}
case "$ROUTE_LAN" in 0|1) ;; *) fail "invalid route_lan value: $ROUTE_LAN" ;; esac

CARRIER="${INTERFACE}_wg"
PEER="${CARRIER}_peer"
RULE="${CARRIER}_rule"
NAT="${CARRIER}_nat"

[ -z "$(uci -q get "network.$CARRIER")" ] ||
	[ "$(uci -q get "network.$CARRIER.proto")" = wireguard ] ||
	fail "network.$CARRIER is already used by a non-WireGuard interface"
[ -z "$(uci -q get "network.$PEER")" ] ||
	[ "$(uci -q get "network.$PEER")" = wireguard_"$CARRIER" ] ||
	fail "network.$PEER is already used by another peer"

table=$(uci -q get "network.$CARRIER.ip4table" || true)
if [ -z "$table" ]; then
	used=" $(uci show network | sed -n "s/^network\.[^.]*\.ip4table='\([0-9]*\)'$/\1/p" | tr '\n' ' ') "
	table=51820
	while case "$used" in *" $table "*) true ;; *) false ;; esac; do
		table=$((table + 1))
	done
fi
case "$table" in ''|*[!0-9]*) fail "invalid WireGuard routing table: $table" ;; esac

priority=$(uci -q get "network.$RULE.priority" || true)
if [ "$ROUTE_LAN" = 1 ] && [ -z "$priority" ]; then
	used_priorities=" $(uci show network | sed -n "s/^network\.[^.]*\.priority='\([0-9]*\)'$/\1/p" | tr '\n' ' ') "
	priority=9999
	while case "$used_priorities" in *" $priority "*) true ;; *) false ;; esac; do
		priority=$((priority - 1))
		[ "$priority" -ge 1 ] || fail "no free routing-rule priority"
	done
fi

uci set "network.$CARRIER=interface" || fail "cannot create WireGuard interface"
uci set "network.$CARRIER.proto=wireguard" || fail "cannot set WireGuard protocol"
uci set "network.$CARRIER.private_key=$PRIV" || fail "cannot set WireGuard private key"
uci -q delete "network.$CARRIER.addresses" || true
for address in $(printf '%s' "$ADDR" | tr ',' ' '); do
	[ -n "$address" ] || continue
	uci add_list "network.$CARRIER.addresses=$address" || fail "cannot set WireGuard addresses"
done
uci set "network.$CARRIER.mtu=$MTU" || fail "cannot set WireGuard MTU"
uci set "network.$CARRIER.ip4table=$table" || fail "cannot set WireGuard routing table"

uci set "network.$PEER=wireguard_$CARRIER" || fail "cannot create WireGuard peer"
uci set "network.$PEER.public_key=$PUB" || fail "cannot set WireGuard peer key"
if [ -n "$PSK" ]; then
	uci set "network.$PEER.preshared_key=$PSK" || fail "cannot set WireGuard preshared key"
else
	uci -q delete "network.$PEER.preshared_key" || true
fi
uci set "network.$PEER.endpoint_host=127.0.0.2" || fail "cannot set local relay endpoint"
uci set "network.$PEER.endpoint_port=$LP" || fail "cannot set local relay port"
uci set "network.$PEER.persistent_keepalive=$KEEPALIVE" || fail "cannot set WireGuard keepalive"
uci -q delete "network.$PEER.allowed_ips" || true
for allowed in $(printf '%s' "$ALLOWED" | tr ',' ' '); do
	[ -n "$allowed" ] || continue
	uci add_list "network.$PEER.allowed_ips=$allowed" || fail "cannot set WireGuard allowed IPs"
done
uci set "network.$PEER.route_allowed_ips=1" || fail "cannot enable WireGuard routes"

if [ "$ROUTE_LAN" = 1 ]; then
	uci set "network.$RULE=rule" || fail "cannot create LAN routing rule"
	uci set "network.$RULE.in=lan" || fail "cannot set LAN routing rule"
	uci set "network.$RULE.lookup=$table" || fail "cannot set LAN routing table"
	uci set "network.$RULE.priority=$priority" || fail "cannot set LAN routing priority"
else
	uci -q delete "network.$RULE" || true
fi

uci set "firewall.$NAT=nat" || fail "cannot create WireGuard NAT rule"
uci set "firewall.$NAT.name=$CARRIER-snat" || fail "cannot name WireGuard NAT rule"
uci set "firewall.$NAT.family=ipv4" || fail "cannot set WireGuard NAT family"
uci set "firewall.$NAT.src=mrtt" || fail "cannot set WireGuard NAT source zone"
uci set "firewall.$NAT.device=$CARRIER" || fail "cannot set WireGuard NAT device"
uci set "firewall.$NAT.target=SNAT" || fail "cannot set WireGuard NAT target"
uci set "firewall.$NAT.snat_ip=$SNAT_IP" || fail "cannot set WireGuard NAT address"
case "$CARRIER" in
	mrtt*) ;;
	*)
		uci -q get firewall.mrtt.network | tr ' ' '\n' | grep -qx "$CARRIER" ||
			uci add_list "firewall.mrtt.network=$CARRIER" ||
			fail "cannot add WireGuard carrier to the mrtt firewall zone"
		;;
esac

uci commit network || fail "cannot commit WireGuard network configuration"
uci commit firewall || fail "cannot commit WireGuard firewall configuration"
[ ! -x /etc/init.d/firewall ] || /etc/init.d/firewall reload ||
	fail "cannot reload the firewall"
if [ -x /etc/init.d/network ]; then
	/etc/init.d/network reload || fail "cannot reload network configuration"
fi
ifdown "$CARRIER" >/dev/null 2>&1 || true
ifup "$CARRIER" || fail "cannot bring up WireGuard carrier $CARRIER"

logger -t mrtt-wg "WireGuard carrier $CARRIER provisioned from $WG"
echo "WireGuard carrier $CARRIER provisioned"
