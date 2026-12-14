// Exercise LuCI's actual module loader and Chromium's HTTP cache on loopback.
// The device-side test separately renders this same Ucode template.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const { chromium } = require('playwright');
const { wrap, emptyRpc } = require('../tests/luci-page.cjs');

const root = process.argv[2];
const rendered = process.argv[3];
if (!root) throw Error('Usage: node browser-test.cjs <firmware www or extracted luci_ipks directory>');
const roots = fs.existsSync(path.join(root, 'luci-static')) ? [root] :
    fs.readdirSync(root).map(name => path.join(root, name, 'www'));
const views = ['network/interfaces', 'network/hosts', 'status/channel_analysis', 'status/nftables',
    'pw2-platform/catalog', 'mt3600be-routing/overview'];
const template = fs.readFileSync(path.join(__dirname, 'view.ut'), 'utf8');
const covered = new Set([...template.matchAll(/\bview\s*==\s*'([^']+)'/g)].map(m => m[1]));
assert.deepEqual(covered, new Set(views), 'cache template and upgrade test matrix disagree');
const personal = path.join(__dirname, '..', 'personal');
const installer = fs.readFileSync(path.join(personal, 'rule-tools.sh'), 'utf8');
const assets = new Set([...installer.matchAll(/\$web\/view\/([\w/-]+)\.js/g)].map(m => m[1]));
const menus = new Set();
function inspectMenus(dir) {
    for (const entry of fs.readdirSync(dir, {withFileTypes:true})) {
        const file = path.join(dir, entry.name);
        if (entry.isDirectory()) inspectMenus(file);
        else if (entry.name.endsWith('.json')) {
            for (const spec of Object.values(JSON.parse(fs.readFileSync(file, 'utf8'))))
                if (spec?.action?.type === 'view') menus.add(spec.action.path);
        }
    }
}
inspectMenus(path.join(personal, 'rules'));
assert.ok(menus.size >= 2);
assert.deepEqual(menus, assets, 'service menus must match installed JS paths');
for (const view of menus) assert.ok(covered.has(view), 'missing cache key for ' + view);
const script = template.match(/<script>([\s\S]+?)<\/script>/)[1];
const installed = new Set();
let templateInstalled = false;
const loads = [];

function html(view) {
    if (rendered && templateInstalled && (installed.has(view) || view === 'status/overview'))
        return wrap(fs.readFileSync(path.join(rendered, view + '.html'), 'utf8'));
    // Same-size replacement, same reproducible mtime and same-second ctime.
    const fields = { inode: installed.has(view) ? 2 : 1, size: 100, mtime: 0, ctime: 101 };
    const conditional = /{% if \(asset\): %}([\s\S]*?){% else %}([\s\S]*?){% endif %}/;
    const js = script.replace(conditional, templateInstalled && covered.has(view) ? '$1' : '$2')
        .replaceAll('{{ view }}', view).replace(/{{ \+asset\.(\w+) }}/g, (_, key) => fields[key]);
    return wrap(`<div id="view"></div><script>${js}</script>`);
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
            finish('application/json','no-store',JSON.stringify(emptyRpc(JSON.parse(body))));
        });
        return;
    }
    if (!url.pathname.startsWith('/luci-static/')) { res.writeHead(404); res.end(); return; }
    const name = url.pathname.match(/^\/luci-static\/resources\/view\/(.+)\.js$/)?.[1];
    if (name && [...views, 'status/overview'].includes(name)) {
        const marker = installed.has(name) ? 'fixed' : 'stock';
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
        // First isolate invalidate-on-replace even when only the inode changes.
        // Then exercise the real board-rendered script for the installed views.
        for (const view of views) {
            await viewPage(view, 'fixed');
            const patchedVersion = loads.at(-1)[1];
            assert.match(patchedVersion, /^stock-glui1-/);
            const count = loads.length;
            await viewPage(view, 'fixed');
            assert.equal(loads.length, count, 'unchanged views should stay cacheable');
            installed.delete(view);
            await viewPage(view, 'stock');
            assert.notEqual(loads.at(-1)[1], patchedVersion);
        }
        await viewPage('status/overview', 'stock');
        assert.equal(loads.at(-1)[1], 'stock');
        console.log('PASS actual Chromium cache, %d stale modules recovered, stable reuse, independent removal, stock isolation (%s)', views.length, rendered ? 'firmware template' : 'equal-size fixture');
    } finally {
        if (browser) await browser.close();
        server.closeAllConnections();
        await new Promise(resolve => server.close(resolve));
    }
})().catch(e => { console.error(e); process.exitCode = 1; });
