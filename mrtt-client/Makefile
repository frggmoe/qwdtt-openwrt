# SPDX-License-Identifier: GPL-3.0-or-later

include $(TOPDIR)/rules.mk

PKG_NAME:=mrtt-client
PKG_VERSION:=1.5.4
PKG_RELEASE:=1

PKG_MAINTAINER:=
PKG_LICENSE:=GPL-3.0-or-later

include $(INCLUDE_DIR)/package.mk

define Package/mrtt-client
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=VPN
  TITLE:=MRTT raw and WireGuard client
  URL:=https://github.com/frggmoe/qwdtt-openwrt
  DEPENDS:=+ca-bundle +kmod-tun +ip-full +kmod-wireguard +wireguard-tools
endef

define Package/mrtt-client/description
The MRTT server-bound raw-IP and WireGuard relay client. It has its own binary,
netifd protocol, runtime files and firewall zone and can coexist with
qwdtt-client.
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/mrtt-client/install
	test -f ./files/mrtt-client
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) ./files/mrtt-client $(1)/usr/bin/mrtt-client
	$(INSTALL_DIR) $(1)/lib/netifd/proto
	$(INSTALL_BIN) ./files/mrtt.sh $(1)/lib/netifd/proto/mrtt.sh
	$(INSTALL_BIN) ./files/mrtt-up.sh $(1)/lib/netifd/mrtt-up.sh
	$(INSTALL_BIN) ./files/mrtt-error.sh $(1)/lib/netifd/mrtt-error.sh
	$(INSTALL_BIN) ./files/mrtt-relay-up.sh $(1)/lib/netifd/mrtt-relay-up.sh
	$(INSTALL_BIN) ./files/mrtt-wg-setup.sh $(1)/lib/netifd/mrtt-wg-setup.sh
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/mrtt.defaults $(1)/etc/uci-defaults/99-mrtt
endef

define Package/mrtt-client/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
[ "$${PKG_UPGRADE}" = 1 ] && exit 0

for tunnel in $$(uci -q show network | \
	sed -n "s/^network\.\([^.=]*\)\.proto='mrtt'$$/\1/p"); do
	carrier="$${tunnel}_wg"
	ifdown "$$tunnel" 2>/dev/null
	ifdown "$$carrier" 2>/dev/null
	[ ! -e "/sys/class/net/$$tunnel/tun_flags" ] || ip link del "$$tunnel" 2>/dev/null
	if [ "$$(uci -q get "network.$$carrier.proto")" = wireguard ] &&
	   [ "$$(uci -q get "network.$${carrier}_peer")" = "wireguard_$$carrier" ] &&
	   [ "$$(uci -q get "network.$${carrier}_peer.endpoint_host")" = 127.0.0.2 ]; then
		uci -q delete "network.$${carrier}_peer"
		uci -q delete "network.$$carrier"
		uci -q delete "network.$${carrier}_rule"
		uci -q delete "firewall.$${carrier}_nat"
		uci -q del_list "firewall.mrtt.network=$$carrier"
	fi
	rm -rf "/etc/mrtt/$$tunnel"
done
uci commit network
uci commit firewall
rm -rf /var/run/mrtt /var/run/mrtt-secret
rmdir /etc/mrtt 2>/dev/null
exit 0
endef

define Package/mrtt-client/postrm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
[ "$${PKG_UPGRADE}" = 1 ] && exit 0

uci -q delete firewall.mrtt_lan
uci -q delete firewall.mrtt
uci commit firewall
[ ! -x /etc/init.d/firewall ] || /etc/init.d/firewall restart >/dev/null 2>&1
exit 0
endef

$(eval $(call BuildPackage,mrtt-client))
