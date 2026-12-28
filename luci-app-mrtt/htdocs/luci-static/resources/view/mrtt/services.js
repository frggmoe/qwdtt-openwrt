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
	if (uci.get('network', carrier, 'proto') == 'wireguard' &&
		uci.get('network', peer) == 'wireguard_' + carrier &&
		uci.get('network', peer, 'endpoint_host') == '127.0.0.2')
		uci.remove('network', carrier + '_rule');
}

function editor(section, isNew) {
	var id = isNew ? textInput(defaultName()) : null;
	var address = textInput(section.peer_host);
	var port = textInput(section.peer_port || '56000');
	var localPort = textInput(section.listen_port || nextPort());
	var password = textInput(section.password, 'password');
	var device = textInput(section.device_id, 'text', 'router-name');
	var workers = textInput(section.workers || '9', 'number');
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
		device_id: device,
		workers: workers
	};
	var box = E('section', { 'class': 'cbi-section' }, [
		E('h3', [ isNew ? _('Add WireGuard relay') : section['.name'] ]),
		E('div', { 'class': 'cbi-section-descr' }, [
			_('Import the MRTT link. Its server keeps the linked account; no account credentials are stored on the router.')
		]),
		isNew ? E('div', { 'class': 'cbi-value' }, [
			E('label', { 'class': 'cbi-value-title' }, [ _('Service name (max 12 characters)') ]),
			E('div', { 'class': 'cbi-value-field' }, [ id ])
		]) : E([])
	]);

	function field(name, label, input, note) {
		box.appendChild(E('div', { 'class': 'cbi-value' }, [
			E('label', { 'class': 'cbi-value-title' }, [ label ]),
			E('div', { 'class': 'cbi-value-field' }, [
				input,
				note ? E('div', { 'class': 'cbi-value-description' }, [ note ]) : E([])
			])
		]));
	}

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
				callParseLink(link.value.trim(), 'wireguard', false).then(function(result) {
					if (!result || !result.settings)
						throw new Error((result && result.error) || _('The link could not be read.'));
					var s = result.settings;
					setValue({ fields: fields }, 'peer_host', s.peer_host);
					setValue({ fields: fields }, 'peer_port', s.peer_port || '56000');
					setValue({ fields: fields }, 'password', s.password);
					if (s.listen_port)
						setValue({ fields: fields }, 'listen_port', s.listen_port);
					if (s.workers)
						setValue({ fields: fields }, 'workers', s.workers);
					editorServerAccess = s.server_access || '';
					link.value = '';
					status.textContent = s.warnings && s.warnings.indexOf('admin_port') >= 0
						? _('The link contains the admin API port; the default WireGuard port will be used.')
						: _('Link imported. Set a unique device ID, then save.');
				}).catch(function(error) {
					status.textContent = error.message;
				});
			}
		}, [ _('Import link') ]),
		status
	]), _('Only WireGuard relay mode is created here.'));
	field('peer_host', _('Server host'), address);
	field('peer_port', _('Server UDP port'), port);
	field('listen_port', _('Local relay port'), localPort);
	field('password', _('Connection password'), password);
	field('route_lan', _('Route LAN through this tunnel'), routeLan,
		_('Only one MRTT service can be the default route for the LAN.'));
	field('device_id', _('Unique device ID'), device);
	field('workers', _('Workers'), workers,
		_('The client starts workers in groups of 9; use 9, 18, …, up to 108.'));

	var editorServerAccess = section.server_access || '';

	box.appendChild(E('div', { 'class': 'right' }, [
		E('button', {
			'type': 'button',
			'class': 'btn cbi-button-save',
			'click': function() {
				var name = isNew ? id.value.trim() : section['.name'];
				var host = address.value.trim();
				var peerPort = port.value.trim() || '56000';
				var relayPort = localPort.value.trim() || '9000';
				var deviceID = device.value.trim();
				var workerCount = Number(workers.value);
				if (!/^[A-Za-z0-9_]{1,12}$/.test(name))
					return notify(_('Use a service name of 1–12 letters, digits or underscores.'), true);
				if (uci.get('network', name) != null && name != section['.name'])
					return notify(_('That service name is already in use.'), true);
				if (!/^[A-Za-z0-9._:%-]+$/.test(host))
					return notify(_('Enter a valid server host.'), true);
				if (!/^\d+$/.test(peerPort) || +peerPort < 1 || +peerPort > 65535 ||
					!/^\d+$/.test(relayPort) || +relayPort < 1 || +relayPort > 65535)
					return notify(_('Server and local ports must be between 1 and 65535.'), true);
				if (!password.value || /[\u0000-\u001f]/.test(password.value))
					return notify(_('Enter a connection password without control characters.'), true);
				if (!deviceID || /[\s\u0000-\u001f]/.test(deviceID))
					return notify(_('Enter a unique device ID.'), true);
				if (!Number.isInteger(workerCount) || workerCount < 9 ||
					workerCount > 108 || workerCount % 9 != 0)
					return notify(_('Workers must be a multiple of 9 between 9 and 108.'), true);
				var owner = null;
				uci.sections('network', 'interface', function(other) {
					if (other['.name'] != name &&
						(other.proto == 'mrtt' || other.proto == 'qwdtt') &&
						String(other.device_id || '') == deviceID)
						owner = other['.name'];
					if (other['.name'] != name && other.proto == 'mrtt' &&
						String(other.listen_port || '9000') == relayPort)
						owner = owner || other['.name'];
				});
				if (owner)
					return notify(_('The device ID or local relay port is already used by %s.').format(owner), true);

				if (routeLan.checked) {
					uci.sections('network', 'interface', function(other) {
						if (other['.name'] == name || other.proto != 'mrtt')
							return;
						uci.set('network', other['.name'], 'route_lan', '0');
						removeGeneratedRoute(other['.name']);
					});
				}
				else {
					removeGeneratedRoute(name);
				}

				if (isNew)
					uci.add('network', 'interface', name);
				uci.set('network', name, 'proto', 'mrtt');
				uci.set('network', name, 'mode', 'wireguard');
				uci.set('network', name, 'peer_host', host);
				uci.set('network', name, 'peer_port', peerPort);
				uci.set('network', name, 'listen_port', relayPort);
				uci.set('network', name, 'password', password.value);
				uci.set('network', name, 'route_lan', routeLan.checked ? '1' : '0');
				uci.set('network', name, 'device_id', deviceID);
				uci.set('network', name, 'workers', workerCount);
				uci.set('network', name, 'vk_auth', 'teams');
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
				if (!window.confirm(_('Remove this MRTT WireGuard service and its generated carrier?')))
					return;
				var carrier = section['.name'] + '_wg';
				var peerSection = carrier + '_peer';
				var route = carrier + '_rule';
				var nat = carrier + '_nat';
				var table = uci.get('network', carrier, 'ip4table');
				uci.remove('network', section['.name']);
				if (uci.get('network', carrier, 'proto') == 'wireguard' &&
					uci.get('network', peerSection) == 'wireguard_' + carrier &&
					uci.get('network', peerSection, 'endpoint_host') == '127.0.0.2') {
					uci.remove('network', peerSection);
					uci.remove('network', carrier);
					if (table && uci.get('network', route, 'lookup') == table)
						uci.remove('network', route);
					if (uci.get('firewall', nat, 'device') == carrier &&
						uci.get('firewall', nat, 'src') == 'mrtt')
						uci.remove('firewall', nat);
					uci.remove_list('firewall', 'mrtt', 'network', carrier);
				}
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
			E('h2', [ _('MRTT WireGuard services') ]),
			E('p', { 'class': 'cbi-section-descr' }, [
				_('Manage MRTT server links and WireGuard relays here. The relay creates and repairs its WireGuard interface, routes and firewall rules when the server configuration arrives.')
			])
		]);
		var found = false;
		uci.sections('network', 'interface', function(section) {
			if (section.proto != 'mrtt' || section.mode != 'wireguard')
				return;
			found = true;
			root.appendChild(editor(section, false).node);
		});
		if (!found)
			root.appendChild(E('p', { 'class': 'cbi-section-descr' }, [
				_('No WireGuard relay services are configured yet.')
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
