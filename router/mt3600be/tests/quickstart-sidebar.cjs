// Render the real, unmodified Argon sidebar with the GL beta2 LuCI loader.
// The only backend is an in-memory menu response on a reserved fixture origin.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');

const [firmware, argon, sidebar, footer, login] = process.argv.slice(2);
if (!firmware || !argon || !sidebar || !footer || !login)
  throw Error('Expected LuCI assets, menu-argon.js, sidebar.js and rendered authenticated/unauthenticated Argon pages');
const roots = fs.existsSync(path.join(firmware, 'luci-static')) ? [firmware] :
  fs.readdirSync(firmware).map(pkg => path.join(firmware, pkg, 'www'));
const origin = 'http://quickstart-fixture.invalid';
const sid = '00000000000000000000000000000000';
const adminUrl = '/cgi-bin/luci/admin/quickstart';
const key = 'mt3600be-quickstart-menu-v1';
const footerScripts = [...fs.readFileSync(footer, 'utf8').matchAll(/<script[^>]*>([^<]*?)<\/script>/g)]
  .map(match => match[1]).filter(script => script.includes("L.require('" + key + "')"));
assert.equal(footerScripts.length, 1, 'Argon footer should load the installed menu module once');
const loginHtml = fs.readFileSync(login, 'utf8');
assert.match(loginHtml, /var luciLocation\s*=/);
assert.doesNotMatch(loginHtml, /L\.require\(|mt3600be-quickstart-menu|menu-argon/);
const assets = Object.fromEntries([['menu-argon', argon], [key, sidebar]].map(
  ([name, file]) => ['/luci-static/resources/' + name + '.js', file]));

function node(title, order, children = {}) {
  return { title, order, children, satisfied: true };
}
function menu(fresh, wifi) {
  const children = {
    logout: node('Logout', 90), quickstart: node('QuickStart', 1),
    status: node('Status', 10), system: node('System', 20),
    store: node('iStore', 28), services: node('Services', 30),
    network: node('Network', 50, { wan: node('WAN', 8), lan: node('LAN', 4) }),
    mtk: node('MTK', 60), extraA: node('Extra A', 79), extraB: node('Extra B', 78),
    hidden: { ...node('Restricted', 10), satisfied: false }, untitled: { satisfied: true }
  };
  if (fresh) children.network_guide = node('NetworkGuide', 2);
  if (wifi) children.quickwifi = node('Wireless', 3);
  return { children: { admin: node('Administration', 0, children) } };
}

async function scenario(browser, { patched, wifi, restricted = false }) {
  const context = await browser.newContext({ serviceWorkers: 'block' });
  const page = await context.newPage();
  page.setDefaultTimeout(10000);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  const server = menu(true, wifi);
  if (restricted) server.children.admin.children.network_guide.satisfied = false;
  const cached = menu(false, wifi);
  // Both reads and invalidation must be scoped to the active LuCI session.
  await page.addInitScript(({ sid, cached }) => {
    if (!sessionStorage.getItem('luci-session-store'))
      sessionStorage.setItem('luci-session-store', JSON.stringify({ [sid]: { menu: cached, sample: 'keep' } }));
  }, { sid, cached });
  let requests = 0;
  const entry = patched ? footerScripts[0] : "L.require('menu-argon')";
  const html = `<!doctype html><meta charset="utf-8"><link rel="stylesheet" href="/luci-static/bootstrap/cascade.css"><body>
    <div id="indicators"></div><ul id="modemenu"></ul><nav id="mainmenu"></nav><div id="tabmenu"></div>
    <main id="maincontent"><div id="view"></div></main><script src="/luci-static/resources/cbi.js"></script>
    <script src="/luci-static/resources/luci.js"></script><script>window.L = new LuCI({
      resource:'/luci-static/resources',base_url:'/luci-static/resources',media:'/luci-static/bootstrap',
      documentroot:'/www',scriptname:'/cgi-bin/luci',ubuspath:'/ubus',requestpath:['admin','quickstart'],
      dispatchpath:['admin','quickstart'],nodespec:{satisfied:true,readonly:false}, pollinterval:1,
      token:'fixture',sessionid:'${sid}'}); ${entry};</script></body>`;
  await page.route('**/*', async route => {
    const url = new URL(route.request().url());
    assert.equal(url.origin, origin);
    if (url.pathname === adminUrl) return route.fulfill({ contentType:'text/html', body:html });
    if (url.pathname === '/cgi-bin/luci/admin/menu') {
      requests++;
      return route.fulfill({ json:server });
    }
    if (route.request().method() === 'POST') {
      const messages = route.request().postDataJSON();
      const response = msg => ({ jsonrpc:'2.0', id:msg.id, result:msg.method === 'list' ? {} : [0, {}] });
      return route.fulfill({ json:Array.isArray(messages) ? messages.map(response) : response(messages) });
    }
    const file = assets[url.pathname] || roots.map(root => path.join(root, url.pathname.slice(1)))
      .find(candidate => fs.existsSync(candidate) && fs.statSync(candidate).isFile());
    return file ? route.fulfill({ path:file, contentType:url.pathname.endsWith('.js') ? 'application/javascript' : undefined }) :
      route.fulfill({ status:404, body:'' });
  });
  const anchors = page.locator('#mainmenu > .nav > li > [data-title]');
  async function verify() {
    await anchors.first().waitFor();
    const paths = await anchors.evaluateAll(links => links.map(a => a.tagName === 'BUTTON' ?
      a.getAttribute('aria-controls').slice('argon-submenu-'.length) : new URL(a.href).pathname.split('/').pop()));
    const expected = patched ? ['quickstart','status','network',...(restricted ? [] : ['network_guide']),
      ...(wifi ? ['quickwifi'] : []), 'mtk','services','store','system','extraB','extraA','logout'] :
      ['quickstart','status','system','store','services','network','mtk','extraB','extraA','logout'];
    assert.deepEqual(paths, expected);
    const network = page.locator('#mainmenu button[data-title="Network"]');
    await network.click();
    assert.equal(await network.getAttribute('aria-expanded'), 'true');
    assert.deepEqual(await page.locator('#argon-submenu-network li > a').allTextContents(), ['LAN','WAN']);
    assert.equal(await page.evaluate(sid => JSON.parse(sessionStorage.getItem('luci-session-store'))[sid].sample, sid), 'keep');
    assert.deepEqual(errors, []);
  }
  try {
    await page.goto(origin + adminUrl);
    await verify();
    assert.equal(requests, patched ? 1 : 0);
    await page.reload();
    await verify();
    assert.equal(requests, patched ? 1 : 0, 'cached second visit should not request a new menu');
  } finally {
    await context.close();
  }
}

async function main() {
  const browser = await chromium.launch({ executablePath:process.env.CHROMIUM_PATH, headless:true,
    args:['--disable-background-networking','--no-first-run'] });
  try {
    const publicPage = await browser.newPage();
    const errors = [];
    publicPage.on('pageerror', e => errors.push(e.message));
    await publicPage.setContent(loginHtml);
    assert.equal(await publicPage.evaluate(() => typeof luciLocation !== 'undefined'), true);
    assert.deepEqual(errors, [], 'public login must render without initializing LuCI modules');
    await publicPage.close();
    await scenario(browser, { patched:false, wifi:false });
    await scenario(browser, { patched:true, wifi:false });
    await scenario(browser, { patched:true, wifi:true });
    await scenario(browser, { patched:true, wifi:false, restricted:true });
    console.log('PASS stock stale sidebar; patched fresh and repeated navigation, order, optional Wi-Fi, ACLs, submenus, unknown extensions and unauthenticated page');
  } finally {
    await browser.close();
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
