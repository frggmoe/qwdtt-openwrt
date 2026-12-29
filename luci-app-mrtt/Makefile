# SPDX-License-Identifier: GPL-3.0-or-later

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-mrtt
PKG_VERSION:=1.5.3
PKG_RELEASE:=1

PKG_MAINTAINER:=
LUCI_MAINTAINER:=
PKG_LICENSE:=GPL-3.0-or-later

LUCI_TITLE:=MRTT WireGuard services
LUCI_DESCRIPTION:=Manage server-bound MRTT links and isolated WireGuard relays
LUCI_DEPENDS:=+luci-base +mrtt-client +rpcd-mod-ucode +luci-proto-wireguard
LUCI_PKGARCH:=all

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
