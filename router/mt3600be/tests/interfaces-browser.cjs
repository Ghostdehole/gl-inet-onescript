// Run the GL firmware's own LuCI modules in Chromium, with a synthetic ubus and
// UCI backend. No socket or credentials to a real router are used by this test.
// node interfaces-browser.cjs <stock www or extracted luci_ipks directory> <patched interfaces.js>
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');

const [packagesRoot, patchedView] = process.argv.slice(2);
if (!packagesRoot || !patchedView) throw Error('Expected luci_ipks directory and patched interfaces.js');
const packages = fs.existsSync(path.join(packagesRoot, 'luci-static')) ? [packagesRoot] :
  fs.readdirSync(packagesRoot).map(name => path.join(packagesRoot, name, 'www'));
const origin = 'http://luci-fixture.invalid';
const pagePath = '/cgi-bin/luci/admin/network/network';
const viewPath = '/luci-static/resources/view/network/interfaces.js';
const modemNames = ['modem_1_1_s1_6', 'modem_2_1_s1_6'];

function fixture(ordinaryLegacy, variant) {
  let index = 0;
  function section(name, type, options) {
    return { '.name': name, '.type': type, '.anonymous': false, '.index': index++, ...options };
  }
  const network = {
    lan: section('lan', 'interface', { proto: 'static', device: 'br-lan', ipaddr: '192.0.2.1', netmask: '255.255.255.0' }),
    wan: section('wan', 'interface', { proto: 'dhcp', device: 'eth0', metric: '10' })
  };
  for (const name of modemNames) {
    network[name] = section(name, 'interface', { proto: 'dhcpv6', ifname: '@' + name.slice(0, -2), disabled: '1' });
  }
  if (variant === 'parent') network[modemNames[0]].ifname = '@unexpected_parent';
  if (variant === 'lookalike') {
    const name = 'modem_3_1_s1_6';
    network[name] = section(name,'interface',{ proto:'dhcpv6', ifname:'@modem_3_1_s1' });
  }
  if (variant === 'bridge') network.oldbridge = section('oldbridge','interface',{ type:'bridge', ifname:'eth2 eth3' });
  if (ordinaryLegacy) network.legacy = section('legacy', 'interface', { proto: 'dhcp', ifname: 'eth2' });
  return { network, dhcp: {}, firewall: {}, system: {}, luci: {}, wireless: {} };
}

function backend(configs) {
  const writes = [];
  const applies = [];
  let notifyWrite;
  const firstWrite = new Promise(resolve => { notifyWrite = resolve; });
  function call(msg) {
    const [, obj, method, params = {}] = msg.params || [];
    const { config, section, values } = params;
    let result = {};
    if (msg.method === 'list') return { jsonrpc: '2.0', id: msg.id, result: {} };
    if (obj === 'uci' && method === 'get') result = { values: configs[config] || {} };
    else if (obj === 'uci' && ['set', 'delete', 'add', 'order'].includes(method)) {
      writes.push({ method, ...structuredClone(params) });
      notifyWrite();
      const file = configs[config] ||= {};
      if (method === 'set') {
        assert.ok(file[section], 'Unknown fixture section ' + section);
        for (const [key, value] of Object.entries(values)) {
          if (value === '') delete file[section][key];
          else file[section][key] = value;
        }
      } else if (method === 'delete') {
        if (params.options) for (const key of params.options) delete file[section][key];
        else delete file[section];
      } else if (method === 'add') {
        const name = params.name || 'fixture' + writes.length;
        file[name] = { '.type': params.type, '.name': name, '.index': Object.keys(file).length, ...values };
        result = { section: name };
      }
    } else if (obj === 'uci' && ['apply','confirm','revert','commit'].includes(method)) applies.push(method);
    else if (obj === 'session' && method === 'access') result = { access: true };
    else if (obj === 'uci' && method === 'changes') result = { changes: {} };
    else if (obj === 'network' && method === 'get_proto_handlers') result = { dhcp: {}, dhcpv6: {}, static: {}, none: {} };
    else if (obj === 'network.interface' && method === 'dump') {
      result = { interface: Object.values(configs.network).map(s => ({
        interface: s['.name'], proto: s.proto, device: s.device, l3_device: s.device,
        up: !!s.device, available: true, autostart: !s.disabled,
        'ipv4-address': [], 'ipv6-address': [], route: []
      })) };
    } else if (obj === 'luci-rpc' && method === 'getNetworkDevices') {
      for (const [i, name] of ['eth0', 'br-lan', 'eth2'].entries()) {
        result[name] = { ifindex: i+1, devtype: 'ethernet', type: 1, mtu: 1500,
          stats: {}, flags: { up: true }, link: { carrier: true }, ipaddrs: [], ip6addrs: [] };
      }
    } else if (obj === 'luci-rpc' && method === 'getBoardJSON') result = { model: { id: 'glinet,gl-mt3600be' }, network: {} };
    else if (obj === 'file' && method === 'list') result = { entries: [] };
    else if (obj === 'file' && method === 'read') result = { data: '' };
    else if (obj === 'file' && method === 'exec') result = { code: 0, stdout: '' };
    return { jsonrpc: '2.0', id: msg.id, result: [0, result] };
  }
  return { writes, applies, firstWrite, call };
}

const html = `<!doctype html><meta charset="utf-8"><link rel="stylesheet" href="/luci-static/bootstrap/cascade.css"><body>
<div id="indicators"></div><main id="maincontent"><div id="view"></div></main>
<script src="/luci-static/resources/cbi.js"></script><script src="/luci-static/resources/luci.js"></script>
<script>
window.L = new LuCI({ base_url:'/luci-static/resources', resource:'/luci-static/resources',
  media:'/luci-static/bootstrap', documentroot:'/www', scriptname:'/cgi-bin/luci', ubuspath:'/ubus',
  requestpath:['admin','network','network'], nodespec:{satisfied:true,readonly:false},
  pollinterval:1, token:'fixture', sessionid:'00000000000000000000000000000000' });
L.require('view.network.interfaces');
</script></body>`;

async function open(browser, { patched, mixed, variant }) {
  const configs = fixture(mixed, variant);
  const rpc = backend(configs);
  const context = await browser.newContext({ serviceWorkers: 'block' });
  const errors = [];
  const page = await context.newPage();
  page.setDefaultTimeout(8000);
  page.on('pageerror', error => { errors.push(error.message); console.error('LuCI:', error.stack); });
  await page.route('**/*', async route => {
    const url = new URL(route.request().url());
    assert.equal(url.origin, origin);
    if (url.pathname === pagePath) return route.fulfill({ contentType: 'text/html', body: html });
    if (route.request().method() === 'POST') {
      if (url.pathname.startsWith('/ubus') || url.pathname.startsWith('/cgi-bin/luci/admin/ubus')) {
        const msg = route.request().postDataJSON();
        const result = Array.isArray(msg) ? msg.map(rpc.call) : rpc.call(msg);
        return route.fulfill({ json: result });
      }
      // Migration's apply flow calls the web endpoint after the UCI RPC writes.
      if (url.pathname.includes('/admin/uci/')) {
        rpc.applies.push(url.pathname);
        return route.fulfill({ json: { token: 'fixture', timeout: 90 } });
      }
      throw Error('Unexpected POST ' + url.pathname);
    }
    const file = patched && url.pathname === viewPath ? patchedView :
      packages.map(root => path.join(root, url.pathname.slice(1))).find(file => fs.existsSync(file) && fs.statSync(file).isFile());
    return file ? route.fulfill({path: file, contentType: file.endsWith('.js')?'application/javascript':undefined}) :
      route.fulfill({status:404, body:''});
  });
  await page.goto(origin + pagePath);
  return { page, context, configs, rpc, errors };
}

function protectedState(test) {
  return structuredClone(modemNames.map(name => test.configs.network[name]));
}
function assertUntouched(test, expected) {
  assert.deepEqual(protectedState(test), expected);
  assert.ok(!test.rpc.writes.some(w => w.config === 'network' && modemNames.includes(w.section)));
  assert.deepEqual(test.errors, []);
}

async function editWAN(test) {
  const {page} = test;
  const wan = page.locator('.cbi-section-table-row[data-sid="wan"]').first();
  await wan.getByRole('button', {name:'Edit',exact:true}).click();
  const dialog = page.locator('.modal').filter({hasText:'Interfaces » wan'}).last();
  await dialog.getByText('Advanced Settings', {exact:true}).first().click();
  const metric = dialog.locator('input[id="widget.cbid.network.wan.metric"]');
  assert.equal(await metric.inputValue(), '10');
  await metric.fill('17');
  await dialog.getByRole('button', {name:'Save',exact:true}).click();
  await page.waitForFunction(()=>!document.body.classList.contains('modal-overlay-active'));
  await page.locator('#view .cbi-page-actions').getByRole('button',{name:'Save',exact:true}).click();
  await page.waitForFunction(()=>L.uci.get('network','wan','metric')==='17');
  assert.equal(test.configs.network.wan.metric, '17');
  assert.ok(test.rpc.writes.some(w => w.config === 'network' && w.section === 'wan' && w.values?.metric === '17'));
}

async function main() {
  const browser = await chromium.launch({executablePath: process.env.CHROMIUM_PATH, headless:true,
    args:['--disable-background-networking','--no-first-run']});
  try {
    let t = await open(browser,{patched:false,mixed:false});
    await t.page.getByText('Network ifname configuration migration',{exact:true}).waitFor();
    assert.deepEqual(t.rpc.writes, []);
    await t.context.close();
    console.log('PASS: stock view displays the reported migration dialog');

    t = await open(browser,{patched:true,mixed:false});
    const before = protectedState(t);
    await t.page.locator('.cbi-section-table-row[data-sid="wan"]').first().waitFor();
    for (const name of modemNames) {
      assert.equal(await t.page.locator('.cbi-section-table-row[data-sid="' + name + '"]').count(), 0);
      await t.page.locator('[data-gl-cellular-ipv6="' + name + '"]').waitFor();
    }
    await t.page.reload();
    await t.page.locator('#gl-cellular-ipv6').waitFor();
    assert.deepEqual(t.rpc.writes, []);
    assert.deepEqual(t.rpc.applies, []);
    await editWAN(t);
    assertUntouched(t, before);
    await t.context.close();
    console.log('PASS: open/reload issued zero UCI writes; WAN edit/save changed metric 10 to 17; both modem sections identical');

    t = await open(browser,{patched:true,mixed:true});
    const mixedBefore = protectedState(t);
    await t.page.getByRole('button',{name:'Continue',exact:true}).click();
    await Promise.race([t.rpc.firstWrite, new Promise((_, reject)=>{
      const timeout = setTimeout(()=>reject(Error('Expected migration write')), 5000);
      timeout.unref();
    })]);
    assert.equal(t.configs.network.legacy.device,'eth2');
    assert.equal(t.configs.network.legacy.ifname,undefined);
    assert.ok(t.rpc.writes.every(w => w.config === 'network' && w.section === 'legacy'));
    assertUntouched(t,mixedBefore);
    await t.context.close();
    console.log('PASS: mixed migration writes only the ordinary legacy interface');
    for (const [variant, prompt] of [['parent','ifname'],['lookalike','ifname'],['bridge','bridge']]) {
      t = await open(browser,{patched:true,mixed:false,variant});
      await t.page.getByText('Network ' + prompt + ' configuration migration',{exact:true}).waitFor();
      assert.deepEqual(t.rpc.writes, []);
      assert.deepEqual(t.errors, []);
      await t.context.close();
      console.log('PASS: original migration prompt retained for ' + variant);
    }
  } finally { await browser.close(); }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
