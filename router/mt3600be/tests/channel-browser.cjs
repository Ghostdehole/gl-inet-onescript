// Exercise the firmware's LuCI/CBI/RPC/graph code against a local UCI and iwinfo fixture.
// node channel-browser.cjs <firmware www or extracted luci_ipks directory> <patched channel_analysis.js>
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');
const [packagesRoot, patchedView] = process.argv.slice(2);
const packages = fs.existsSync(path.join(packagesRoot, 'luci-static')) ? [packagesRoot] :
    fs.readdirSync(packagesRoot).map(name => path.join(packagesRoot, name, 'www'));
const origin = 'http://channel-test.invalid';
const viewPath = '/luci-static/resources/view/status/channel_analysis.js';
const pagePath = '/cgi-bin/luci/admin/status/channel_analysis';
const uci = {};
function section(sid, type, opts) {
    uci[sid] = { '.name': sid, '.type': type, '.index': Object.keys(uci).length, '.anonymous': false, ...opts };
}
section('MT7993_1_1', 'wifi-device', {});
section('MT7993_1_2', 'wifi-device', {});
section('halow0', 'wifi-device', {});
section('ap2', 'wifi-iface', { device: 'MT7993_1_1', ifname: 'ra0' });
section('ap5', 'wifi-iface', { device: 'MT7993_1_2', ifname: 'rai0' });
const radios = {
    ra0: {channel: 11, frequency: 2462, htmode: 'HE20', band: 2},
    rai0: {channel: 48, frequency: 5240, htmode: 'HE80', band: 5}
};
const html = `<!doctype html><html lang="en"><meta charset="utf-8">
<style>div[data-tab]:not([data-tab-active=true]) {display:none}</style>
<body><div id="indicators"></div><main id="maincontent"><div id="view"></div></main>
<script src="/luci-static/resources/cbi.js"></script><script src="/luci-static/resources/luci.js"></script>
<script>window.L=new LuCI({base_url:'/luci-static/resources',resource:'/luci-static/resources',media:'/luci-static/bootstrap',
documentroot:'/www',scriptname:'/cgi-bin/luci',ubuspath:'/ubus',requestpath:['admin','status','channel_analysis'],
nodespec:{satisfied:true,readonly:false},pollinterval:1,token:'fixture',sessionid:'00000000000000000000000000000000'});
L.require('view.status.channel_analysis');</script></body></html>`;

async function scenario(browser, {patched, available}) {
    const page = await browser.newPage();
    page.setDefaultTimeout(6000);
    const scans = [], errors = [], writes = [];
    page.on('pageerror', e => { errors.push(e.message); console.error(e.stack); });
    let scanFails = false;
    const call = msg => {
        const [,obj,method,params = {}] = msg.params || [];
        let value = {}, code = 0;
        if (msg.method === 'list') return {jsonrpc:'2.0',id:msg.id,result:{}};
        if (obj === 'uci' && method === 'get') value = {values: params.config === 'wireless' ? uci : {}};
        if (obj === 'uci' && ['set','add','delete','apply','commit'].includes(method)) writes.push(method);
        if (obj === 'session' && method === 'access') value = {access:true};
        if (obj === 'iwinfo') {
            const info = available && radios[params.device];
            if (!info) code = 4;
            else if (method === 'info') value = info;
            else if (method === 'freqlist') value = {results:[{channel:info.channel, mhz:info.frequency, band:info.band}]};
            else if (method === 'scan') {
                scans.push(params.device);
                if (scanFails) code = 9;
                else value = {results: info.band === 5 ? [] : [
                    {bssid:'02:00:00:00:00:01',mode:'Master',ssid:'demo-local',channel:11,signal:-48,quality:50,quality_max:70}
                ]};
            }
        }
        return {jsonrpc:'2.0',id:msg.id,result:code ? [code] : [code,value]};
    };
    try {
        await page.route('**/*', async route => {
            const url = new URL(route.request().url());
            assert.equal(url.origin, origin);
            if (url.pathname === pagePath) return route.fulfill({contentType:'text/html',body:html});
            if (route.request().method() === 'POST') {
                const msg = route.request().postDataJSON();
                return route.fulfill({json: Array.isArray(msg) ? msg.map(call) : call(msg)});
            }
            if (url.pathname.endsWith('/svg/channel_analysis.svg'))
                return route.fulfill({contentType:'image/svg+xml',body:'<svg xmlns="http://www.w3.org/2000/svg" width="100%" height="400"></svg>'});
            const file = patched && url.pathname === viewPath ? patchedView :
                packages.map(p => path.join(p, url.pathname.slice(1))).find(p => fs.existsSync(p) && fs.statSync(p).isFile());
            return file ? route.fulfill({path:file, contentType:file.endsWith('.js') ? 'application/javascript' : undefined}) :
                route.fulfill({status:404,body:''});
        });
        await page.goto(origin + pagePath);
        await page.getByText('Channel Analysis', {exact:true}).waitFor();
        if (!patched) {
            assert.equal(await page.locator('[data-tab]').count(),0);
            return;
        }
        const passive = page.locator('[data-mt3600be="local-channels"]');
        if (!available) {
            await passive.getByText('The wireless driver did not report channel information.').waitFor();
            assert.ok(await page.getByRole('button',{name:'Refresh Channels'}).isDisabled());
            return;
        }
        for (const [dev, info] of Object.entries(radios)) {
            const row = passive.getByText(dev,{exact:true}).locator('..');
            await row.getByText(String(info.channel),{exact:true}).waitFor();
            await row.getByText(info.frequency+' MHz',{exact:true}).waitFor();
            await row.getByText(info.htmode,{exact:true}).waitFor();
        }
        await page.getByText('Use Refresh Channels to scan for nearby networks.').first().waitFor();
        await page.getByText('rai0 (5GHz)',{exact:true}).click();
        assert.deepEqual(scans, []);
        const refresh = page.getByRole('button',{name:'Refresh Channels'});
        await refresh.click();
        await page.getByText('No neighboring networks were reported for this band.').waitFor();
        await page.getByText('ra0 (2.4GHz)',{exact:true}).click();
        await refresh.click();
        await page.getByText('demo-local',{exact:false}).last().waitFor();
        assert.ok(await page.locator('svg polyline').count() > 0);
        scanFails = true;
        await refresh.click();
        await page.getByText('The driver could not complete this scan.').waitFor();
        assert.deepEqual(scans, ['rai0','ra0','ra0']);
    } finally {
        assert.deepEqual(writes, []);
        assert.deepEqual(errors, []);
        await page.close();
    }
}
(async () => {
    const browser = await chromium.launch({executablePath:process.env.CHROMIUM_PATH,headless:true,
        args:['--disable-background-networking','--no-first-run']});
    try {
        await scenario(browser,{patched:false,available:true});
        await scenario(browser,{patched:true,available:true});
        await scenario(browser,{patched:true,available:false});
        console.log('PASS: stock blank, two passive radios, no automatic scans, per-band manual results/plot/error, no-data state, zero UCI writes');
    } finally { await browser.close(); }
})().catch(e => {console.error(e); process.exitCode=1;});
