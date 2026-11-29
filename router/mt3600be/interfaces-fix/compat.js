// GL 4.11.0 uses these legacy aliases when managing its cellular IPv6 links.
function isGlCellularIPv6(section) {
    if (!section || section['.type'] !== 'interface' || section.proto !== 'dhcpv6' ||
        section.device || section.type === 'bridge')
        return false;

    const name = section['.name'];
    return (name === 'modem_1_1_s1_6' || name === 'modem_2_1_s1_6') &&
        section.ifname === '@' + name.slice(0, -2);
}

function updateGlCellularStatus(root, networks) {
    for (const label of root.querySelectorAll('[data-gl-cellular-ipv6]')) {
        const name = label.getAttribute('data-gl-cellular-ipv6');
        const net = networks.find(network => network.getName() === name);
        label.textContent = net ? (net.isUp() ? _('Connected') : _('Disconnected')) : _('Not present');
    }
}

// Keep these rows outside the writable GridSection, including its save/parse path.
function renderGlCellularGrid(sections, nodes) {
    const grid = form.GridSection.prototype.renderContents.call(this, sections, nodes);
    const cellular = uci.sections('network', 'interface').filter(isGlCellularIPv6);
    if (!cellular.length)
        return grid;

    const chinese = /^zh/i.test(document.documentElement.lang || L.env.lang || '');
    const rows = cellular.map(section => E('tr', { 'class': 'tr' }, [
        E('td', { 'class': 'td' }, section['.name']),
        E('td', { 'class': 'td' }, section.ifname),
        E('td', { 'class': 'td', 'data-gl-cellular-ipv6': section['.name'] })
    ]));
    const panel = E('div', { id: 'gl-cellular-ipv6' }, [
        E('h3', {}, chinese ? '蜂窝 IPv6（GL 原厂管理）' : 'Cellular IPv6 (managed by GL.iNet)'),
        E('table', { 'class': 'table' }, [
            E('thead', {}, E('tr', { 'class': 'tr' }, [
                E('th', { 'class': 'th', scope: 'col' }, _('Interface')),
                E('th', { 'class': 'th', scope: 'col' }, _('Device')),
                E('th', { 'class': 'th', scope: 'col' }, _('Status'))
            ])),
            E('tbody', {}, rows)
        ])
    ]);
    updateGlCellularStatus(panel, this.networks);
    grid.appendChild(panel);
    return grid;
}
