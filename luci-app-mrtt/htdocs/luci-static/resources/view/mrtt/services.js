'use strict';
'require view';
'require dom';
'require rpc';
'require uci';
'require ui';

var callParseLink = rpc.declare({
	object: 'luci.mrtt',
	method: 'parseLink',
	params: [ 'link', 'mode', 'no_dtls' ]
});

function textInput(value, type, placeholder) {
	return E('input', {
		'class': 'cbi-input-text',
		'type': type || 'text',
		'value': value || '',
		'placeholder': placeholder || ''
	});
}

function setValue(editor, name, value) {
	editor.fields[name].value = value == null ? '' : String(value);
}

function notify(message, error) {
	ui.addNotification(null, E('p', [ message ]), error ? 'error' : 'info');
}

function applyChanges() {
	return uci.save().then(function() {
		return ui.changes.apply();
	}).then(function() {
		window.location.reload();
	});
}

function defaultName() {
	var name = 'mrtt0';
	for (var n = 0; uci.get('network', name) != null; n++)
		name = 'mrtt' + (n + 1);
	return name;
}

function newDeviceID() {
	var bytes = new Uint8Array(16);
	if (!window.crypto || !window.crypto.getRandomValues)
		throw new Error(_('The browser cannot generate a service identifier.'));
	window.crypto.getRandomValues(bytes);
	return Array.prototype.map.call(bytes, function(value) {
		return ('0' + value.toString(16)).slice(-2);
	}).join('');
}

function nextPort() {
	var used = {};
	uci.sections('network', 'interface', function(section) {
		if (section.proto == 'mrtt' && section.listen_port)
			used[String(section.listen_port)] = true;
	});
	for (var port = 9000; port < 10000; port++)
		if (!used[String(port)])
			return String(port);
	return '9000';
}

function routeLanDefault(except) {
	var found = false;
	uci.sections('network', 'interface', function(section) {
		if (section['.name'] != except && section.proto == 'mrtt' &&
			String(section.route_lan || '1') != '0')
			found = true;
	});
	return !found;
}

function removeGeneratedRoute(name) {
	var carrier = name + '_wg';
	var peer = carrier + '_peer';
	var rawRule = name + '_rule';
	var rawTable = uci.get('network', name, 'ip4table');
	if (uci.get('network', rawRule) == 'rule' &&
		uci.get('network', rawRule, 'in') == 'lan' &&
		String(uci.get('network', rawRule, 'lookup') || '') == String(rawTable || ''))
		uci.remove('network', rawRule);
	if (uci.get('network', carrier, 'proto') == 'wireguard' &&
		uci.get('network', peer) == 'wireguard_' + carrier &&
		uci.get('network', peer, 'endpoint_host') == '127.0.0.2')
		uci.remove('network', carrier + '_rule');
}

function nextRoutingTable(except, preferred) {
	var used = {};
	uci.sections('network', 'interface', function(section) {
		if (section['.name'] != except && /^\d+$/.test(String(section.ip4table || '')))
			used[String(section.ip4table)] = true;
	});
	if (/^\d+$/.test(String(preferred || '')) && +preferred > 0 && +preferred != 254 &&
		!used[String(preferred)])
		return String(preferred);
	for (var table = 51820; table <= 65535; table++)
		if (!used[String(table)])
			return String(table);
	throw new Error(_('No free IPv4 routing table is available.'));
}

function nextRulePriority(except) {
	var used = {};
	uci.sections('network', 'rule', function(section) {
		if (section['.name'] != except && /^\d+$/.test(String(section.priority || '')))
			used[String(section.priority)] = true;
	});
	for (var priority = 9999; priority > 0; priority--)
		if (!used[String(priority)])
			return String(priority);
	throw new Error(_('No free routing-rule priority is available.'));
}

function removeGeneratedCarrier(name) {
	var carrier = name + '_wg';
	var peer = carrier + '_peer';
	var route = carrier + '_rule';
	var nat = carrier + '_nat';
	var table = uci.get('network', carrier, 'ip4table');
	if (uci.get('network', carrier, 'proto') != 'wireguard' ||
		uci.get('network', peer) != 'wireguard_' + carrier ||
		uci.get('network', peer, 'endpoint_host') != '127.0.0.2')
		return;
	uci.remove('network', peer);
	uci.remove('network', carrier);
	if (table && String(uci.get('network', route, 'lookup') || '') == String(table))
		uci.remove('network', route);
	if (uci.get('firewall', nat, 'device') == carrier &&
		uci.get('firewall', nat, 'src') == 'mrtt')
		uci.remove('firewall', nat);
	uci.remove_list('firewall', 'mrtt', 'network', carrier);
}

function editor(section, isNew) {
	var id = isNew ? textInput(defaultName()) : null;
	var mode = E('select', {}, [
		E('option', { 'value': 'wireguard' }, [ _('WireGuard relay') ]),
		E('option', { 'value': 'rawtun' }, [ _('Raw-IP tunnel') ])
	]);
	mode.value = section.mode || 'wireguard';
	var address = textInput(section.peer_host);
	var port = textInput(section.peer_port || (mode.value == 'rawtun' ? '' : '56000'));
	var localPort = textInput(section.listen_port || nextPort());
	var password = textInput(section.password, 'password');
	var deviceID = section.device_id || null;
	var workers = textInput(section.workers || '9', 'number');
	var authMode = E('select', {}, [
		E('option', { 'value': 'server' }, [ _('Account linked to this MRTT link') ]),
		E('option', { 'value': 'teams' }, [ _('VK Teams') ])
	]);
	authMode.value = section.auth_mode || (section.server_access ? 'server' : 'teams');
	var routeLan = E('input', {
		'type': 'checkbox',
		'checked': section.route_lan == null
			? routeLanDefault(section['.name'])
			: String(section.route_lan) != '0'
	});
	var link = E('textarea', {
		'class': 'cbi-input-textarea',
		'rows': 3,
		'style': 'width:100%; box-sizing:border-box',
		'placeholder': 'mrtt://…'
	});
	var status = E('div');
	var fields = {
		peer_host: address,
		peer_port: port,
		listen_port: localPort,
		password: password,
		workers: workers
	};
	var listenPortRow;
	var box = E('section', { 'class': 'cbi-section' }, [
		E('h3', [ isNew ? _('Add MRTT service') : section['.name'] ]),
		E('div', { 'class': 'cbi-section-descr' }, [
			_('Import the MRTT link. Its server keeps the linked account; no account credentials are stored on the router.')
		]),
		isNew ? E('div', { 'class': 'cbi-value' }, [
			E('label', { 'class': 'cbi-value-title' }, [ _('Service name') ]),
			E('div', { 'class': 'cbi-value-field' }, [ id ])
		]) : E([])
	]);

	function field(name, label, input, note) {
		var row = E('div', { 'class': 'cbi-value' }, [
			E('label', { 'class': 'cbi-value-title' }, [ label ]),
			E('div', { 'class': 'cbi-value-field' }, [
				input,
				note ? E('div', { 'class': 'cbi-value-description' }, [ note ]) : E([])
			])
		]);
		box.appendChild(row);
		return row;
	}

	field('mode', _('Tunnel mode'), mode,
		_('Raw mode requires the server to expose its separate -listen-raw UDP listener.'));
	field('_link', _('MRTT link'), E('div', [
		link,
		E('button', {
			'type': 'button',
			'class': 'btn cbi-button-action',
			'click': function() {
				if (!link.value.trim()) {
					status.textContent = _('Paste an MRTT link first.');
					return;
				}
				status.textContent = _('Reading link…');
				callParseLink(link.value.trim(), mode.value, false).then(function(result) {
					if (!result || !result.settings)
						throw new Error((result && result.error) || _('The link could not be read.'));
					var s = result.settings;
					setValue({ fields: fields }, 'peer_host', s.peer_host);
					setValue({ fields: fields }, 'peer_port',
						s.peer_port || (mode.value == 'rawtun' ? '' : '56000'));
					setValue({ fields: fields }, 'password', s.password);
					if (s.listen_port)
						setValue({ fields: fields }, 'listen_port', s.listen_port);
					if (s.workers)
						setValue({ fields: fields }, 'workers', s.workers);
					editorServerAccess = s.server_access || '';
					authMode.value = editorServerAccess ? 'server' : 'teams';
					link.value = '';
					status.textContent = mode.value == 'rawtun'
						? _('Link imported. Confirm the UDP port matches the server raw listener.')
						: s.warnings && s.warnings.indexOf('admin_port') >= 0
						? _('The link contains the admin API port; the default WireGuard port will be used.')
						: _('Link imported. Choose the account source, then save.');
				}).catch(function(error) {
					status.textContent = error.message;
				});
			}
		}, [ _('Import link') ]),
		status
	]), _('The link does not identify a separate raw-listener port.'));
	field('peer_host', _('Server host'), address);
	field('peer_port', _('Server UDP port'), port,
		_('For raw mode, enter the exact UDP port configured by the server’s -listen-raw option.'));
	listenPortRow = field('listen_port', _('Local relay port'), localPort);
	field('password', _('Connection password'), password);
	field('auth_mode', _('Account source'), authMode,
		_('Server-linked mode does not silently fall back to VK Teams.'));
	field('route_lan', _('Route LAN through this tunnel'), routeLan,
		_('Only one MRTT service can be the default route for the LAN.'));
	field('workers', _('Workers'), workers,
		_('The client starts workers in groups of 9; use 9, 18, …, up to 108.'));

	var editorServerAccess = section.server_access || '';
	var previousMode = mode.value;
	mode.addEventListener('change', function() {
		if (mode.value == 'rawtun' && previousMode == 'wireguard' && port.value == '56000')
			port.value = '';
		else if (mode.value == 'wireguard' && !port.value)
			port.value = '56000';
		listenPortRow.style.display = mode.value == 'wireguard' ? '' : 'none';
		previousMode = mode.value;
	});
	listenPortRow.style.display = mode.value == 'wireguard' ? '' : 'none';

	box.appendChild(E('div', { 'class': 'right' }, [
		E('button', {
			'type': 'button',
			'class': 'btn cbi-button-save',
			'click': function() {
				var name = isNew ? id.value.trim() : section['.name'];
				var host = address.value.trim();
				var tunnelMode = mode.value;
				var peerPort = port.value.trim() || (tunnelMode == 'wireguard' ? '56000' : '');
				var relayPort = localPort.value.trim() || '9000';
				var workerCount = Number(workers.value);
				var previousTunnelMode = section.mode || 'wireguard';
				var rawTable = null;
				var rawRule = name + '_rule';
				var rawPriority = null;
				try {
					if (!deviceID || /[\s\u0000-\u001f|]/.test(deviceID))
						deviceID = newDeviceID();
				}
				catch (error) {
					return notify(error.message, true);
				}
				if (!/^[A-Za-z0-9_]{1,15}$/.test(name) ||
					(tunnelMode == 'wireguard' && name.length > 12))
					return notify(tunnelMode == 'wireguard'
						? _('Use a WireGuard service name of 1–12 letters, digits or underscores.')
						: _('Use a raw service name of 1–15 letters, digits or underscores.'), true);
				if (uci.get('network', name) != null && name != section['.name'])
					return notify(_('That service name is already in use.'), true);
				if (!/^[A-Za-z0-9._:%-]+$/.test(host))
					return notify(_('Enter a valid server host.'), true);
				if (!/^\d+$/.test(peerPort) || +peerPort < 1 || +peerPort > 65535 ||
					(tunnelMode == 'wireguard' &&
						(!/^\d+$/.test(relayPort) || +relayPort < 1 || +relayPort > 65535)))
					return notify(_('Server and local ports must be between 1 and 65535.'), true);
				if (!password.value || /[\u0000-\u001f]/.test(password.value))
					return notify(_('Enter a connection password without control characters.'), true);
				if (authMode.value == 'server' && !editorServerAccess)
					return notify(_('Import an MRTT link with a server-linked account, or select VK Teams.'), true);
				if (!Number.isInteger(workerCount) || workerCount < 9 ||
					workerCount > 108 || workerCount % 9 != 0)
					return notify(_('Workers must be a multiple of 9 between 9 and 108.'), true);
				var owner = null;
				uci.sections('network', 'interface', function(other) {
					if (other['.name'] != name &&
						(other.proto == 'mrtt' || other.proto == 'qwdtt') &&
						String(other.device_id || '') == deviceID)
						owner = other['.name'];
					if (tunnelMode == 'wireguard' && other['.name'] != name &&
						other.proto == 'mrtt' && (other.mode || 'wireguard') == 'wireguard' &&
						String(other.listen_port || '9000') == relayPort)
						owner = owner || other['.name'];
				});
				if (owner)
					return notify(_('The service identifier or WireGuard relay port is already used by %s.').format(owner), true);
				if (tunnelMode == 'rawtun') {
					try {
						rawTable = nextRoutingTable(name,
							previousTunnelMode == 'rawtun' ? section.ip4table : null);
						if (routeLan.checked) {
							if (uci.get('network', rawRule) &&
								uci.get('network', rawRule) != 'rule')
								return notify(_('The network section %s is already in use.').format(rawRule), true);
							rawPriority = uci.get('network', rawRule, 'priority') ||
								nextRulePriority(rawRule);
						}
					}
					catch (error) {
						return notify(error.message, true);
					}
				}

				if (!isNew && previousTunnelMode == 'wireguard' && tunnelMode == 'rawtun')
					removeGeneratedCarrier(name);
				if (routeLan.checked) {
					uci.sections('network', 'interface', function(other) {
						if (other['.name'] == name || other.proto != 'mrtt')
							return;
						uci.set('network', other['.name'], 'route_lan', '0');
						removeGeneratedRoute(other['.name']);
					});
				}
				else
					removeGeneratedRoute(name);

				if (isNew)
					uci.add('network', 'interface', name);
				uci.set('network', name, 'proto', 'mrtt');
				uci.set('network', name, 'mode', tunnelMode);
				uci.set('network', name, 'peer_host', host);
				uci.set('network', name, 'peer_port', peerPort);
				if (tunnelMode == 'wireguard')
					uci.set('network', name, 'listen_port', relayPort);
				else
					uci.unset('network', name, 'listen_port');
				uci.set('network', name, 'password', password.value);
				uci.set('network', name, 'route_lan', routeLan.checked ? '1' : '0');
				uci.set('network', name, 'device_id', deviceID);
				uci.set('network', name, 'workers', workerCount);
				uci.set('network', name, 'auth_mode', authMode.value);
				if (tunnelMode == 'rawtun') {
					uci.set('network', name, 'ip4table', rawTable);
					if (routeLan.checked) {
						if (!uci.get('network', rawRule))
							uci.add('network', 'rule', rawRule);
						uci.set('network', rawRule, 'in', 'lan');
						uci.set('network', rawRule, 'lookup', rawTable);
						uci.set('network', rawRule, 'priority', rawPriority);
					}
					else {
						removeGeneratedRoute(name);
					}
				}
				else {
					removeGeneratedRoute(name);
					uci.unset('network', name, 'ip4table');
				}
				uci.unset('network', name, 'vk_auth');
				uci.unset('network', name, 'hash');
				if (editorServerAccess)
					uci.set('network', name, 'server_access', editorServerAccess);
				else
					uci.unset('network', name, 'server_access');
				applyChanges().catch(function(error) {
					notify(error.message, true);
				});
			}
		}, [ _('Save and apply') ])
	]));
	if (!isNew) {
		box.lastChild.appendChild(E('button', {
			'type': 'button',
			'class': 'btn cbi-button-remove',
			'click': function() {
				if (!window.confirm(_('Remove this MRTT service and any generated WireGuard carrier?')))
					return;
				removeGeneratedRoute(section['.name']);
				removeGeneratedCarrier(section['.name']);
				uci.remove('network', section['.name']);
				applyChanges().catch(function(error) {
					notify(error.message, true);
				});
			}
		}, [ _('Remove') ]));
	}

	return { node: box, fields: fields, setServerAccess: function(value) { editorServerAccess = value; } };
}

return view.extend({
	load: function() {
		return uci.load('network');
	},

	render: function() {
		var root = E('div', [
			E('h2', [ _('MRTT services') ]),
			E('p', { 'class': 'cbi-section-descr' }, [
				_('Manage MRTT server links, raw-IP tunnels and WireGuard relays here. Raw mode uses the server’s separate raw listener; WireGuard mode creates and repairs its carrier when the server configuration arrives.')
			])
		]);
		var found = false;
		uci.sections('network', 'interface', function(section) {
			if (section.proto != 'mrtt')
				return;
			found = true;
			root.appendChild(editor(section, false).node);
		});
		if (!found)
			root.appendChild(E('p', { 'class': 'cbi-section-descr' }, [
				_('No MRTT services are configured yet.')
			]));
		var add = E('button', {
			'type': 'button',
			'class': 'btn cbi-button-add',
			'click': function() {
				var blank = { '.name': defaultName(), mode: 'wireguard', listen_port: nextPort(), workers: '9' };
				var item = editor(blank, true);
				root.insertBefore(item.node, add);
			}
		}, [ _('Add service') ]);
		root.appendChild(add);
		return root;
	}
});
