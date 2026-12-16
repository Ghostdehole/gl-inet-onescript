const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {gunzipSync} = require('node:zlib');
const {chromium} = require(process.env.PLAYWRIGHT_MODULE || 'playwright');
const { wrap, emptyRpc } = require('./luci-page.cjs');

const www = path.resolve(process.argv[2]);
const native = '/cgi-bin/luci';
const protectedPath = native + '/admin/network/hosts';
const correct = 'Fixture:/ 中+&=';
// Use the entries read back from the installed menu, not a direct LuCI
// address. The separate Chromium cache test leaves HTTP caching enabled.
const fixture = process.argv[3] && path.resolve(process.argv[3]);
const menus = new Map();
if (fixture) {
    for (const name of ['pw2-platform-catalog', 'mt3600be-routing']) {
        const spec = JSON.parse(fs.readFileSync(path.join(fixture, name + '.json'), 'utf8'));
        for (const [route, item] of Object.entries(spec)) {
            assert.match(route, /^admin\/services\/[a-z0-9_]+$/);
            assert.equal(item.action.type, 'view');
            assert.match(item.action.path, /^[a-z0-9-]+\/[a-z]+$/);
            const file = path.join(fixture, 'rendered', item.action.path + '.html');
            const resource = '/luci-static/resources/view/' + item.action.path + '.js';
            menus.set(native + '/' + route, {title:item.title, resource, page:wrap(fs.readFileSync(file, 'utf8'))});
        }
    }
    assert.deepEqual([...menus.values()].map(row => row.title), ['平台出站目录', '分流增强']);
}
// Read the homepage and the generated runtime from a clean ARM64 all installation.
const home = fs.readFileSync(path.join(www, 'gl_home.html'), 'utf8');
const tags = [...home.matchAll(/<script src="(\/js\/glinjector-\d+\.js)"><\/script>/g)];
assert.equal(tags.length, 1, 'The installed homepage must load exactly one GlInjector runtime');
assert.ok(fs.statSync(path.join(www, tags[0][1])).isFile());
const login = '<form><input name="luci_username"><input type="password" name="luci_password"></form>';

function serveStatic(route, resource, root = www) {
    const file = path.resolve(root, '.' + resource);
    if (!file.startsWith(root + path.sep)) return route.abort();
    const compressed = !fs.existsSync(file);
    const source = compressed ? file + '.gz' : file;
    if (!fs.existsSync(source) || !fs.statSync(source).isFile()) return route.fulfill({status: 404, body: ''});
    const types = {'.js':'application/javascript', '.json':'application/json', '.css':'text/css', '.svg':'image/svg+xml'};
    const bytes = fs.readFileSync(source);
    return route.fulfill({contentType: types[path.extname(file)] || 'application/octet-stream', body: compressed ? gunzipSync(bytes) : bytes});
}

function rpcResult(call) {
    // Responses to the public initialization calls used by the real build-1204 Vue app.
    if (call.method === 'challenge') return {alg:1, nonce:'fixture-nonce', salt:'fixture-salt'};
    if (call.method === 'login') return {sid:'fixture-gl-session'};
    if (call.params?.[2] === 'get_lang') return {lang:'zh-cn', list:[]};
    if (call.params?.[2] === 'load_locales') return {};
    return {model:'mt3600be', hostname:'GL-MT3600BE', firmware_version:'4.11.0', initialized:true, inited_internet:true};
}

async function check(browser, scheme, mode) {
    const origin = scheme + '://router.test';
    const cookie = scheme === 'http' ? 'sysauth_http' : 'sysauth_https';
    const typed = mode === 'invalid' ? 'wrong-fixture' : correct;
    const context = await browser.newContext({serviceWorkers:'block', locale:'zh-CN'});
    let queries = 0, glLogins = 0;
    const page = await context.newPage();
    const hasSession = async req => (await req.allHeaders()).cookie?.split('; ').includes(cookie + '=fixture');
    await context.route('**/*', async route => {
        const req = route.request(), u = new URL(req.url());
        // Capture every request in process; even unexpected destinations cannot reach the network.
        if (u.origin !== origin) return route.abort();
        const html = (status, body, headers={}) => route.fulfill({status, body, headers:{'content-type':'text/html; charset=utf-8', ...headers}});
        if (u.pathname === '/') return html(200, home);
        if (u.pathname === '/rpc') {
            const data = req.postDataJSON();
            const reply = call => {
                if (call.method === 'login') glLogins++;
                return {jsonrpc:'2.0',id:call.id,result:rpcResult(call)};
            };
            return route.fulfill({json:Array.isArray(data) ? data.map(reply) : reply(data)});
        }
        if (u.searchParams.has('luci_password') || u.searchParams.has('luci_username')) {
            queries++;
            assert.equal(req.method(), 'GET');
            assert.equal(u.pathname, native);
            assert.equal(u.searchParams.get('luci_username'), 'root');
            assert.equal(u.searchParams.get('luci_password'), typed);
            if (typed !== correct) return html(403, login);
            return html(200, '<p>Authenticated</p>', {'set-cookie': cookie + '=fixture; Path=/cgi-bin/luci; SameSite=Strict; HttpOnly' + (scheme === 'https' ? '; Secure' : '')});
        }
        if (fixture && u.pathname.startsWith('/luci-static/'))
            return serveStatic(route, decodeURIComponent(u.pathname), path.join(fixture, 'www'));
        if (fixture && req.method() === 'POST' && u.pathname.startsWith('/ubus'))
            return route.fulfill({json:emptyRpc(req.postDataJSON())});
        if (u.pathname.startsWith(native)) {
            if (!await hasSession(req)) return html(403, login);
            if (menus.has(u.pathname)) return html(200, menus.get(u.pathname).page);
            return html(200, '<a href="/cgi-bin/luci/admin/network/hosts">Network</a>' +
                [...menus].map(([url,item]) => `<a href="${url}">${item.title}</a>`).join(''));
        }
        return serveStatic(route, decodeURIComponent(u.pathname));
    });
    try {
        const before = await page.goto(origin + protectedPath);
        assert.equal(before.status(), 403);
        await page.goto(origin + '/#/login');
        const luci = page.locator('.gli-luci-btn:visible');
        await luci.waitFor();
        if (mode === 'empty') {
            await luci.click();
            // Form validation is asynchronous. Wait for the Vue form to show the user's error.
            await page.locator('.el-form-item.is-error').first().waitFor();
            assert.equal(queries, 0);
            assert.equal(glLogins, 0);
            return;
        }
        await page.locator('input[type=password]:visible').first().fill(typed);
        const auth = page.waitForResponse(res => new URL(res.url()).searchParams.has('luci_password'));
        if (mode === 'gl') {
            const gl = page.waitForResponse(res => new URL(res.url()).pathname === '/rpc' && res.request().postDataJSON().method === 'login');
            await page.locator('.login-btn button:not(.gli-luci-btn):visible').first().click();
            await gl;
        } else await luci.click();
        assert.equal((await auth).status(), mode === 'invalid' ? 403 : 200);
        if (mode === 'valid') await page.waitForURL(origin + native + '/');
        if (mode === 'valid' && fixture) {
            for (const [url, item] of menus) {
                const loaded = page.waitForResponse(r => new URL(r.url()).pathname === item.resource, {timeout:10000});
                await page.getByRole('link', {name:item.title, exact:true}).click();
                const response = await loaded;
                assert.equal(page.url(), origin + url);
                const target = new URL(response.url());
                assert.equal(target.origin, origin);
                assert.match(target.searchParams.get('v'), /^stock-glui1-[0-9-]+$/);
                assert.equal(response.status(), 200);
                const src = item.title === '分流增强' ? 'luci/overview.js' : 'luci/platform-catalog.js';
                const expected = fs.readFileSync(path.join(__dirname, '../personal/rules', src), 'utf8').replaceAll('\r\n', '\n');
                assert.equal((await response.text()) === expected, true, 'wrong served script for ' + item.title);
                await page.goto(origin + native + '/');
            }
            console.log('PASS GlInjector LuCI button, installed menu and versioned service files on the login origin', scheme);
        }
        if (mode === 'invalid') {
            await page.locator('input[type=password]:visible').first().waitFor();
            assert.equal(new URL(page.url()).hash, '#/login');
        }
        assert.equal(queries, 1);
        assert.equal(glLogins, mode === 'gl' ? 1 : 0);
        if (mode !== 'gl') {
            const protectedReply = await page.goto(origin + protectedPath);
            assert.equal(protectedReply.status(), mode === 'valid' ? 200 : 403);
            assert.equal(await page.locator('input[name=luci_password]').count(), mode === 'valid' ? 0 : 1);
        }
    } finally { await context.close(); }
}

(async () => {
    const browser = await chromium.launch({executablePath:process.env.EDGE_BIN,
        args:['--no-proxy-server', '--disable-background-networking', '--host-resolver-rules=MAP * ~NOTFOUND']});
    try {
        for (const scheme of ['http','https']) {
            for (const mode of ['empty','invalid','valid','gl']) await check(browser, scheme, mode);
            console.log('PASS build 1204 and original GlInjector', scheme, 'empty, rejected, accepted and regular GL login');
        }
    } finally { await browser.close(); }
})().catch(err => {console.error(err); process.exitCode=1;});
