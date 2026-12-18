# SPDX-License-Identifier: MIT

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-p2pblock
PKG_VERSION:=1.0.0
PKG_RELEASE:=1
PKG_LICENSE:=MIT

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-p2pblock
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=LuCI P2P CDN Upload Blocker (live/video stream PCDN filter)
  DEPENDS:=+luci-base +rpcd +ucode +ucode-mod-fs +ucode-mod-uci +ucode-mod-ubus +nftables-json
  DEFAULT:=n
endef

define Package/luci-app-p2pblock/description
 Block CDN P2P/PCDN upload traffic of live/video streaming apps:
 - dnsmasq sinkhole for builtin + custom PCDN/P2P domains (returns 0.0.0.0 / ::)
 - nftables forward drop for custom IPv4/IPv6 CIDR blacklist (table inet p2pblock)
 - LuCI switch, builtin/custom lists, live rule status and drop counters
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Compile
	true
endef

define Package/luci-app-p2pblock/install
	$(INSTALL_DIR) $(1)/usr/libexec/p2pblock
	$(INSTALL_BIN) ./root/usr/libexec/p2pblock/p2pblock.sh $(1)/usr/libexec/p2pblock/p2pblock.sh

	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./root/etc/config/p2pblock $(1)/etc/config/p2pblock

	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./root/etc/init.d/p2pblock $(1)/etc/init.d/p2pblock

	$(INSTALL_DIR) $(1)/etc/hotplug.d/iface
	$(INSTALL_DATA) ./root/etc/hotplug.d/iface/90-p2pblock $(1)/etc/hotplug.d/iface/90-p2pblock

	$(INSTALL_DIR) $(1)/usr/share/rpcd/ucode
	$(INSTALL_DATA) ./root/usr/share/rpcd/ucode/luci.p2pblock $(1)/usr/share/rpcd/ucode/luci.p2pblock

	$(INSTALL_DIR) $(1)/usr/share/luci/menu.d
	$(INSTALL_DATA) ./root/usr/share/luci/menu.d/luci-app-p2pblock.json $(1)/usr/share/luci/menu.d/luci-app-p2pblock.json

	$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) ./root/usr/share/rpcd/acl.d/luci-app-p2pblock.json $(1)/usr/share/rpcd/acl.d/luci-app-p2pblock.json

	$(INSTALL_DIR) $(1)/usr/share/ucitrack
	$(INSTALL_DATA) ./root/usr/share/ucitrack/luci-app-p2pblock.json $(1)/usr/share/ucitrack/luci-app-p2pblock.json

	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/p2pblock
	$(INSTALL_DATA) ./root/www/luci-static/resources/view/p2pblock/main.js $(1)/www/luci-static/resources/view/p2pblock/main.js
endef

define Package/luci-app-p2pblock/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	rm -rf /tmp/luci-modulecache/ 2>/dev/null || true
	rm -f /tmp/luci-indexcache.* 2>/dev/null || true
	/etc/init.d/rpcd reload >/dev/null 2>&1 || /etc/init.d/rpcd restart >/dev/null 2>&1 || true
	/etc/init.d/p2pblock enable >/dev/null 2>&1 || true
	/etc/init.d/p2pblock restart >/dev/null 2>&1 || true
}
exit 0
endef

define Package/luci-app-p2pblock/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
if [ "$${PKG_UPGRADE}" != "1" ]; then
	/etc/init.d/p2pblock stop >/dev/null 2>&1 || true
	/etc/init.d/p2pblock disable >/dev/null 2>&1 || true
fi
exit 0
endef

define Package/luci-app-p2pblock/postrm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
if [ "$${PKG_UPGRADE}" != "1" ]; then
	rm -f /tmp/dnsmasq.d/p2pblock.conf
	nft list table inet p2pblock >/dev/null 2>&1 && nft delete table inet p2pblock || true
	rm -rf /var/run/p2pblock
	rm -rf /tmp/luci-modulecache/ 2>/dev/null || true
	rm -f /tmp/luci-indexcache.* 2>/dev/null || true
	[ -x /etc/init.d/dnsmasq ] && /etc/init.d/dnsmasq reload >/dev/null 2>&1 || true
fi
exit 0
endef

$(eval $(call BuildPackage,luci-app-p2pblock))
