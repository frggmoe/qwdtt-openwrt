#!/bin/sh
set -eu

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/bin" "$root/run"

cat >"$root/run/mrtt0.wg" <<'EOF'
[Interface]
PrivateKey = private-key
Address = 10.70.0.2/32
MTU = 1320

[Peer]
PublicKey = public-key
PresharedKey = preshared-key
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 30
EOF

cat >"$root/bin/uci" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"$UCI_LOG"
case "$*" in
"-q get network.mrtt0.route_lan")
	[ -n "$ROUTE_LAN" ] || exit 1
	echo "$ROUTE_LAN"
	;;
"-q get network.mrtt0_wg_rule.priority")
	[ "$ROUTE_LAN" = 0 ] && echo 9998
	;;
*"show network"*)
	printf "%s\n" \
		"network.qwdtt0_wg.ip4table='51821'" \
		"network.qwdtt0_wg_rule.priority='10000'" \
		"network.other_rule.priority='9999'"
	;;
*"get network.mrtt0.listen_port"*) echo 9000 ;;
*"get firewall.mrtt.network"*) exit 1 ;;
esac
EOF
cat >"$root/bin/ifdown" <<'EOF'
#!/bin/sh
exit 0
EOF
cat >"$root/bin/ifup" <<'EOF'
#!/bin/sh
printf 'ifup %s\n' "$*" >>"$UCI_LOG"
EOF
cat >"$root/bin/logger" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$root/bin/"*

export INTERFACE=mrtt0
export MRTT_RUN_DIR="$root/run"
export UCI_LOG="$root/uci.log"
export PATH="$root/bin:$PATH"

export ROUTE_LAN=1
output=$(sh ./mrtt-client/files/mrtt-wg-setup.sh)
case "$output" in
	*"WireGuard carrier mrtt0_wg provisioned"*) ;;
	*) echo "WireGuard setup did not complete: $output" >&2; exit 1 ;;
esac

for expected in \
	"set network.mrtt0_wg=interface" \
	"set network.mrtt0_wg.private_key=private-key" \
	"add_list network.mrtt0_wg.addresses=10.70.0.2/32" \
	"set network.mrtt0_wg.ip4table=51820" \
	"set network.mrtt0_wg_peer=wireguard_mrtt0_wg" \
	"set network.mrtt0_wg_peer.endpoint_host=127.0.0.2" \
	"set network.mrtt0_wg_peer.endpoint_port=9000" \
	"set network.mrtt0_wg_peer.preshared_key=preshared-key" \
	"add_list network.mrtt0_wg_peer.allowed_ips=0.0.0.0/0" \
	"add_list network.mrtt0_wg_peer.allowed_ips=::/0" \
	"set network.mrtt0_wg_rule.lookup=51820" \
	"set network.mrtt0_wg_rule.priority=9998" \
	"set firewall.mrtt0_wg_nat.src=mrtt" \
	"set firewall.mrtt0_wg_nat.target=SNAT" \
	"set firewall.mrtt0_wg_nat.snat_ip=10.70.0.2" \
	"ifup mrtt0_wg"; do
	if ! grep -Fqx "$expected" "$UCI_LOG"; then
		echo "WireGuard setup did not issue: $expected" >&2
		cat "$UCI_LOG" >&2
		exit 1
	fi
done

if grep -q 'network\.qwdtt' "$UCI_LOG"; then
	echo "WireGuard setup modified a qWDTT section" >&2
	cat "$UCI_LOG" >&2
	exit 1
fi

printf '%s\n' \
	'[Interface]' \
	'PrivateKey = private-key' \
	'Address = 10.70.0.2/32' \
	'MTU = 1320' \
	'[Peer]' \
	'PublicKey = public-key' \
	'PresharedKey = preshared-key' \
	'AllowedIPs = 0.0.0.0/0, ::/0' \
	'PersistentKeepalive = 30' >"$root/run/mrtt0.wg"
: >"$UCI_LOG"
export ROUTE_LAN=0
output=$(sh ./mrtt-client/files/mrtt-wg-setup.sh)
case "$output" in
	*"WireGuard carrier mrtt0_wg provisioned"*) ;;
	*) echo "WireGuard setup without LAN routing did not complete: $output" >&2; exit 1 ;;
esac
if grep -Eq '^set network\.mrtt0_wg_rule([.=])' "$UCI_LOG"; then
	echo "WireGuard setup created a LAN routing rule when route_lan=0" >&2
	cat "$UCI_LOG" >&2
	exit 1
fi
if ! grep -Fqx -- '-q delete network.mrtt0_wg_rule' "$UCI_LOG"; then
	echo "WireGuard setup did not remove its existing LAN routing rule" >&2
	cat "$UCI_LOG" >&2
	exit 1
fi

echo "mrtt-wg-setup.sh: ok"
