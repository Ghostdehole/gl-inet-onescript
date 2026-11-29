// SPDX-License-Identifier: Apache-2.0
// Appended to the hash-pinned vendor channel_analysis view by install.sh.
const chinese = /^zh/i.test(document.documentElement.lang || L.env.lang || '');
const words = chinese ? {
    local: '本机无线信道', radio: '无线接口', iface: '驱动接口', channel: '主信道',
    freq: '频率', width: '无线模式 / 带宽', waiting: '点击“重新扫描”查看附近网络。',
    none: '无线驱动暂未返回信道信息。', noGraph: '驱动没有提供可用于绘图的频率列表。',
    noNeighbors: '本次扫描没有返回该频段的附近网络。', scanError: '无线驱动未能完成本次扫描。'
} : {
    local: 'Local radio channels', radio: 'Radio', iface: 'Driver interface', channel: 'Primary channel',
    freq: 'Frequency', width: 'Radio mode / width', waiting: 'Use Refresh Channels to scan for nearby networks.',
    none: 'The wireless driver did not report channel information.', noGraph: 'No usable frequency list was reported for the chart.',
    noNeighbors: 'No neighboring networks were reported for this band.', scanError: 'The driver could not complete this scan.'
};

function frequencyBand(record) {
    const band = Number(record.band);
    if ([2, 5, 6].includes(band)) return band;
    const mhz = Number(record.mhz || record.frequency);
    if (mhz >= 2400 && mhz < 2500) return 2;
    if (mhz >= 4900 && mhz < 5925) return 5;
    if (mhz >= 5925 && mhz <= 7125) return 6;
    return null;
}

const legacyScan = upstream.handleScanRefresh;
upstream.strings = words;
upstream.scanInterface = rpc.declare({
    object: 'iwinfo', method: 'scan', params: ['device'], expect: { results: [] }, reject: true
});

upstream.readRadio = async function (section, interfaces) {
    const name = section['.name'];
    const mapped = interfaces.filter(s => s.device === name)
        .flatMap(s => L.toArray(s.ifname)).filter(s => typeof s === 'string' && /^[a-zA-Z0-9_.-]+$/.test(s));
    // Prefer the base AP over virtual APs, stations and MLO links. Keep the
    // regular OpenWrt radio name first on backends that already implement it.
    const primary = mapped.filter(s => /^(ra0|rai0)$/.test(s));
    const fallback = { MT7993_1_1: 'ra0', MT7993_1_2: 'rai0' }[name];
    const candidates = [...new Set([name, ...primary, fallback, ...mapped].filter(Boolean))];
    let current = null;
    for (const iface of candidates) {
        const [info, raw] = await Promise.all([
            this.callInfo(iface).catch(() => ({})),
            this.callFrequencyList(iface).catch(() => [])
        ]);
        const frequencies = (raw || []).map(row => ({
            band: frequencyBand(row), channel: Number(row.channel)
        })).filter(row => row.band && row.channel > 0);
        const row = { name, iface, channel: info.channel, frequency: info.frequency, mode: info.htmode, frequencies };
        if (frequencies.length) return row;
        if (!current && (info.channel || info.frequency)) current = row;
    }
    return current;
};

upstream.load = async function () {
    const [svg] = await Promise.all([
        this.loadSVG(L.resource('svg/channel_analysis.svg')).catch(() => null),
        uci.load('wireless')
    ]);
    const interfaces = uci.sections('wireless', 'wifi-iface');
    const rows = await Promise.all(uci.sections('wireless', 'wifi-device').map(s => this.readRadio(s, interfaces)));
    this.localRadios = rows.filter(Boolean);
    this.radios = {};
    const wifiDevs = Object.create(null);
    for (const row of this.localRadios) {
        if (!svg || !row.frequencies.length) continue;
        const dev = {
            getScanList: async () => {
                const found = await this.scanInterface(row.iface);
                return found.filter(entry => entry && /^([0-9a-f]{2}:){5}[0-9a-f]{2}$/i.test(entry.bssid))
                    .map(entry => {
                        let band = frequencyBand(entry);
                        if (!band) {
                            const matches = row.frequencies.filter(f => f.channel === Number(entry.channel));
                            if (matches.length === 1) band = matches[0].band;
                        }
                        return Object.assign({}, entry, { band });
                    });
            }
        };
        wifiDevs[row.iface] = { dev, freq: row.frequencies };
    }
    this.hasChart = Object.keys(wifiDevs).length > 0;
    return [svg, wifiDevs];
};

upstream.localChannels = function () {
    const content = [E('h3', {}, words.local)];
    if (this.localRadios.length) {
        const head = [words.radio, words.iface, words.channel, words.freq, words.width];
        const rows = this.localRadios.map(r => E('tr', { class: 'tr' },
            [r.name, r.iface, r.channel, r.frequency ? r.frequency + ' MHz' : null, r.mode]
                .map(value => E('td', { class: 'td' }, String(value || '—')))));
        content.push(E('table', { class: 'table' }, [
            E('tr', { class: 'tr table-titles' }, head.map(text => E('th', { class: 'th' }, text))), ...rows
        ]));
    } else content.push(E('p', {}, words.none));
    if (!this.hasChart && this.localRadios.length) content.push(E('p', {}, words.noGraph));
    return E('div', { class: 'cbi-section', 'data-mt3600be': 'local-channels' }, content);
};

upstream.prepareGraph = function (graph, channels, band) {
    // Hidden tabs have width zero. Draw their axis when they first become visible.
    graph.prepare = () => {
        if (graph.ready || graph.graph.offsetWidth <= 2) return;
        this.create_channel_graph(graph, channels, band);
        graph.ready = true;
    };
    graph.tab.addEventListener('cbi-tab-active', () => requestAnimationFrame(graph.prepare));
    requestAnimationFrame(graph.prepare);
};

upstream.handleScanRefresh = async function () {
    const keys = Object.keys(this.radios);
    const active = keys.find(key => this.radios[key].graph.tab.getAttribute('data-tab-active') === 'true') ||
        keys.find(key => this.radios[key].graph.tab.offsetWidth > 0);
    if (!active) return;
    const radio = this.radios[active];
    radio.graph.prepare();
    this.active_tab = active;
    try {
        await legacyScan.call(this);
    } catch (error) {
        cbi_update_table(radio.table, [], E('em', {}, words.scanError));
        return;
    }
    if (!Object.values(radio.scanCache).some(entry => Number(entry.data.band) === Number(radio.band)))
        cbi_update_table(radio.table, [], E('em', {}, words.noNeighbors));
};

return view.extend(upstream);
