// Exercise LuCI's actual module loader and Chromium's HTTP cache on loopback.
// The device-side test separately renders this same Ucode template.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const { chromium } = require('playwright');

const root = process.argv[2];
if (!root) throw Error('Usage: node browser-test.cjs <firmware www or extracted luci_ipks directory>');
const roots = fs.existsSync(path.join(root, 'luci-static')) ? [root] :
    fs.readdirSync(root).map(name => path.join(root, name, 'www'));
const views = ['network/interfaces', 'status/channel_analysis', 'status/nftables'];
const template = fs.readFileSync(path.join(__dirname, 'view.ut'), 'utf8');
const script = template.match(/<script>([\s\S]+?)<\/script>/)[1];
const installed = new Set();
let templateInstalled = false;
const loads = [];

function html(view) {
    const module = installed.has(view) ? 'patched' : 'stock';
    const fields = { inode: 1, size: module.length, mtime: 100, ctime: 101 };
    const conditional = /{% if \(asset\): %}([\s\S]*?){% else %}([\s\S]*?){% endif %}/;
    const js = script.replace(conditional, templateInstalled && views.includes(view) ? '$1' : '$2')
        .replaceAll('{{ view }}', view).replace(/{{ \+asset\.(\w+) }}/g, (_, key) => fields[key]);
    return `<!doctype html><html><meta charset="utf-8"><body><div id="indicators"></div><div id="maincontent"><div id="view"></div></div>
<script src="/luci-static/resources/cbi.js"></script><script src="/luci-static/resources/luci.js?v=stock"></script>
<script>window.L = new LuCI({resource:'/luci-static/resources',media:'/luci-static/bootstrap',documentroot:'/www',
scriptname:'/cgi-bin/luci',ubuspath:'/ubus',requestpath:['admin','status'],nodespec:{satisfied:true,readonly:false},
sessionid:'00000000000000000000000000000000',token:'fixture'});</script><script>${js}</script></body></html>`;
}

function serve(req, res) {
    const url = new URL(req.url, 'http://localhost');
    const finish = (type, cache, body) => {
        res.writeHead(200, {'Content-Type':type,'Cache-Control':cache});
        res.end(body);
    };
    if (url.pathname === '/page') return finish('text/html; charset=utf-8','no-store',html(url.searchParams.get('view')));
    if (req.method === 'POST') {
        let body = '';
        req.on('data', piece => { body += piece; });
        req.on('end', () => {
            const m = JSON.parse(body);
            const reply = msg => ({jsonrpc:'2.0',id:msg.id,result:msg.method === 'list' ? {} : [0,{}]});
            finish('application/json','no-store',JSON.stringify(Array.isArray(m) ? m.map(reply) : reply(m)));
        });
        return;
    }
    if (!url.pathname.startsWith('/luci-static/')) { res.writeHead(404); res.end(); return; }
    const name = url.pathname.match(/^\/luci-static\/resources\/view\/(.+)\.js$/)?.[1];
    if (name && [...views, 'status/overview'].includes(name)) {
        const marker = installed.has(name) ? 'patched' : 'stock';
        loads.push([name, url.searchParams.get('v'), marker]);
        return finish('application/javascript','private, max-age=3600',
            `'require view'; return view.extend({render(){return E('strong',{id:'marker'},'${marker}');}});`);
    }
    const file = roots.map(base => path.join(base, url.pathname.slice(1))).find(f => fs.existsSync(f) && fs.statSync(f).isFile());
    if (!file) { res.writeHead(404); res.end(); return; }
    finish(file.endsWith('.js') ? 'application/javascript' : 'text/plain','private, max-age=3600',fs.readFileSync(file));
}

(async () => {
    const server = http.createServer(serve);
    await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
    let browser;
    try {
        browser = await chromium.launch({executablePath:process.env.CHROMIUM_PATH,
            args:['--disable-background-networking','--no-proxy-server']});
        const page = await browser.newPage();
        const viewPage = async (view, marker) => {
            await page.goto(`http://127.0.0.1:${server.address().port}/page?view=${view}`);
            await page.locator('#marker').waitFor({timeout:8000});
            assert.equal(await page.locator('#marker').textContent(), marker);
            assert.equal(await page.evaluate(() => L.env.resource_version), 'stock');
        };
        for (const view of views) await viewPage(view, 'stock');
        for (const view of views) installed.add(view);
        for (const view of views) await viewPage(view, 'stock');
        assert.equal(loads.length, views.length, 'old assets must actually come from browser cache');
        templateInstalled = true;
        for (const view of views) {
            await viewPage(view, 'patched');
            const patchedVersion = loads.at(-1)[1];
            assert.match(patchedVersion, /^stock-glui1-/);
            installed.delete(view);
            await viewPage(view, 'stock');
            assert.notEqual(loads.at(-1)[1], patchedVersion);
        }
        await viewPage('status/overview', 'stock');
        assert.equal(loads.at(-1)[1], 'stock');
        console.log('PASS actual Chromium cache, 3 stale modules recovered, independent removal, other views retain stock version');
    } finally {
        if (browser) await browser.close();
        server.closeAllConnections();
        await new Promise(resolve => server.close(resolve));
    }
})().catch(e => { console.error(e); process.exitCode = 1; });
