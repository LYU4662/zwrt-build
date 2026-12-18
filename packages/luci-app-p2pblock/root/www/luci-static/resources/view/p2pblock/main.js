'use strict';
'require view';
'require form';
'require rpc';
'require poll';
'require uci';
'require ui';

var callStatus = rpc.declare({
	object: 'luci.p2pblock',
	method: 'status',
	expect: { '': {} }
});

var callApply = rpc.declare({
	object: 'luci.p2pblock',
	method: 'apply',
	expect: { '': {} }
});

function fmtBytes(n) {
	n = Number(n) || 0;
	if (n < 1024)
		return n + ' B';
	if (n < 1024 * 1024)
		return (n / 1024).toFixed(1) + ' KiB';
	if (n < 1024 * 1024 * 1024)
		return (n / 1024 / 1024).toFixed(1) + ' MiB';
	return (n / 1024 / 1024 / 1024).toFixed(2) + ' GiB';
}

function makeBadge(kind, text) {
	var bg = '#e5e7eb', fg = '#374151';
	if (kind === 'ok') { bg = '#dcfce7'; fg = '#166534'; }
	else if (kind === 'warn') { bg = '#fef3c7'; fg = '#92400e'; }
	return E('span', {
		'style': 'display:inline-block;padding:2px 8px;border-radius:10px;font-size:12px;margin:0 6px 4px 0;background:' + bg + ';color:' + fg + ';'
	}, text);
}

return view.extend({
	load: function() {
		return Promise.all([
			uci.load('p2pblock'),
			callStatus().catch(function() { return {}; })
		]);
	},

	render: function(data) {
		var st = data[1] || {};
		var statusBox = E('div', {});

		var makeStatusContent = function(s) {
			s = s || {};
			var cfg = s.config || {};
			var dnsText = cfg.enabled && cfg.block_domains
				? _('已加载 ') + (s.dns_rules || 0) + _(' 条域名规则')
				: _('未启用');
			var ipText = cfg.enabled && cfg.block_ips
				? _('已加载 ') + (s.ip_rules || 0) + _(' 条 IP/CIDR 规则')
				: _('未启用');

			var reloadBtn = E('button', {
				'class': 'btn cbi-button cbi-button-action',
				'click': function() {
					ui.showModal(_('正在应用规则'), [
						E('p', { 'class': 'spinning' }, _('正在重载 DNS 与 nftables 规则...'))
					], 'cbi-modal');
					return callApply().then(function(r) {
						ui.hideModal();
						ui.addNotification(null, E('p', {}, _('规则已重载')), 'info');
						if (r && r.config) refreshStatus(r);
					}).catch(function(err) {
						ui.hideModal();
						ui.addNotification(null, E('p', {}, _('重载失败：') + (err.message || err)), 'danger');
					});
				}
			}, _('立即重载规则'));

			return E('div', {
				'class': 'cbi-section',
				'style': 'padding:12px 14px;margin-bottom:12px;border:1px solid var(--border-color-medium,#d1d5db);border-radius:6px;'
			}, [
				E('div', {
					'style': 'display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:8px;margin-bottom:8px;'
				}, [
					E('strong', {}, _('运行状态')),
					reloadBtn
				]),
				E('div', { 'style': 'margin-bottom:6px;' }, [
					makeBadge(cfg.enabled ? 'ok' : 'warn', cfg.enabled ? _('已启用') : _('已停用')),
					makeBadge(s.dns_active ? 'ok' : 'warn', _('DNS：') + dnsText),
					makeBadge(s.nft_active ? 'ok' : 'warn', _('IP：') + ipText)
				]),
				E('div', { 'style': 'font-size:13px;line-height:1.7;' }, [
					E('div', {}, [
						_('已丢弃转发包：') + (s.dropped_packets || 0) + _(' 个 / ') + fmtBytes(s.dropped_bytes || 0)
					]),
					E('div', { 'style': 'color:var(--text-color-medium,#6b7280);' },
						_('DNS 规则通过 dnsmasq 将 PCDN/P2P 域名解析为 0.0.0.0 与 ::；IP 规则通过独立 nftables 表 inet p2pblock 丢弃转发到黑名单地址的流量。'))
				])
			]);
		};

		var refreshStatus = function(s) {
			if (s && s.config)
				st = s;
			var content = makeStatusContent(st);
			if (typeof statusBox.replaceChildren === 'function')
				statusBox.replaceChildren(content);
			else {
				statusBox.innerHTML = '';
				statusBox.appendChild(content);
			}
		};

		refreshStatus(st);

		poll.add(function() {
			return callStatus().then(function(s) {
				if (s && s.config)
					refreshStatus(s);
			}).catch(function() {});
		}, 5);

		var m = new form.Map('p2pblock', _('P2P / CDN 上传屏蔽'),
			_('控制并屏蔽直播/视频 App 的 CDN P2P 上传流量（PCDN）。'));
		var s = m.section(form.NamedSection, 'main', 'p2pblock', _('屏蔽设置'));
		s.addremove = false;
		s.anonymous = false;

		var o = s.option(form.Flag, 'enabled', _('启用插件'),
			_('总开关；关闭后会移除 DNS 屏蔽与 nftables 规则'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Flag, 'block_domains', _('屏蔽 PCDN/P2P 域名（DNS）'),
			_('将下列域名及其子域名解析为 0.0.0.0 / ::，阻断 App 连接 P2P CDN 节点'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Flag, 'builtin_domains', _('使用内置域名列表'),
			_('内置覆盖爱奇艺 / 腾讯视频 / 优酷 / 哔哩哔哩 / 斗鱼 / 虎牙 / 芒果 / 西瓜 / 喜马拉雅等常见 PCDN 域名'));
		o.default = '1';
		o.rmempty = false;
		o.depends('block_domains', '1');

		o = s.option(form.TextValue, 'custom_domains', _('自定义屏蔽域名'),
			_('空格或换行分隔；填写 example.com 会同时屏蔽其所有子域名'));
		o.rows = 5;
		o.rmempty = true;
		o.depends('block_domains', '1');

		o = s.option(form.Flag, 'block_ips', _('屏蔽自定义 IP/CIDR（nftables）'),
			_('丢弃转发到下列公网 IP/CIDR 的流量，用于 App 硬编码 IP 或绕过 DNS 的情况'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.TextValue, 'custom_ips', _('自定义 IP / CIDR 列表'),
			_('每行或空格分隔一个 IPv4/IPv6 地址或网段，例如 1.2.3.0/24 或 2408:8000::/32'));
		o.rows = 5;
		o.rmempty = true;
		o.depends('block_ips', '1');

		return m.render().then(function(mapEl) {
			return E('div', {}, [ statusBox, mapEl ]);
		});
	}
});
