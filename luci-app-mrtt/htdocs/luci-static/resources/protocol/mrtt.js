// SPDX-License-Identifier: GPL-3.0-or-later
'use strict';
'require network';

return network.registerProtocol('mrtt', {
	getI18n: function() {
		return _('MRTT relay (manage in Applications > Services)');
	},

	getIfname: function() {
		return this._ubus('l3_device') || this.sid;
	},

	getOpkgPackage: function() {
		return 'mrtt-client';
	},

	getIcon: function() {
		return L.resource('icons/tunnel%s.png').format(this.isUp() ? '' : '_disabled');
	},

	isFloating: function() {
		return true;
	},

	isVirtual: function() {
		return true;
	},

	getDevices: function() {
		return null;
	},

	containsDevice: function(ifname) {
		return network.getIfnameOf(ifname) == this.getIfname();
	}
});
