const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');

const root = path.join(__dirname, '..');
const text = name => fs.readFileSync(path.join(root, name), 'utf8');
const patch = text('gl-login-fix/patch.lua');
const old = part => patch.match(new RegExp("local " + part + " = '([^'\\n]+)'"))[1];
const secret = 'Fixture +:&= /测试';
const native = '/cgi-bin/luci/';
// Exercise the existing GL button handler and native URL builder from the shipped APK.
const apk = fs.readFileSync(path.join(root, 'assets/glinjector-3.0.7-r9.apk'));
const src = zlib.inflateRawSync(apk.subarray(4)).toString('utf8');
const builder = src.match(/nativeLuci=path=>\{[^}]+\}/)[0];
assert.ok(src.includes(old('oldfn')) && src.includes(old('oldclick')));
const submit = text('gl-login-fix/login.js');
const page = `<form onsubmit="event.preventDefault();document.title='GL only'"><input type="password" autocomplete="current-password">
    <button id="gl">GL</button><button id="luci">LuCI</button></form><script>
    const ${builder},x=${submit};const n={$el:document,form:{username:'root',password:'stale'}},o=document.querySelector('#luci');
    ${old('newclick')};
    </script>`;

(async()=>{
    const browser = await chromium.launch(process.env.EDGE_BIN ? {executablePath:process.env.EDGE_BIN} : {});
    try {
        for(const [entry, typed, active, passed, port] of [
            ['http://router.test',secret,false,true,'8443'],
            ['https://router.test',secret,false,true,'8443'],
            ['https://router.test','invalid',false,false,'8443'],
            ['http://router.test','',false,false,'8080'],
            ['https://router.test','',true,false,'8443'],
            ['https://router.test:9443',secret,false,false,'8443']
        ]){
            const c=await browser.newContext();
            const calls=[];
            await c.route('**/*',async route=>{
                const req=route.request(), dest=new URL(req.url());
                assert.equal(dest.hostname,'router.test'); assert.equal(dest.search,'');
                if(dest.pathname=='/'){
                    await route.fulfill({contentType:'text/html',body:page});return;
                }
                assert.equal(dest.pathname,native);
                const fields=new URLSearchParams(req.postData()||'');
                const correct=fields.get('luci_username')==='root'&&fields.get('luci_password')===secret;
                const accepted=active || correct;
                calls.push({method:req.method(),port:dest.port,scheme:dest.protocol,keys:[...fields.keys()],correct});
                await route.fulfill({status:accepted?200:403,contentType:'text/html',body:accepted?'Accepted':'Please sign in'});
            });
            const tab=await c.newPage();
            await tab.goto(entry+'/#/login');
            await tab.locator('input').fill(typed);
            await tab.locator('#gl').click();
            assert.equal(await tab.title(),'GL only'); assert.equal(calls.length,0);
            await Promise.all([tab.waitForURL('**/cgi-bin/luci/'),tab.locator('#luci').click()]);
            const mustPost=Boolean(typed)&&!new URL(entry).port;
            assert.deepEqual(calls,[{method:mustPost?'POST':'GET',port,
                scheme:mustPost || entry.startsWith('https')?'https:':'http:',
                keys:mustPost?['luci_username','luci_password']:[],correct:passed}]);
            assert.equal(await tab.locator('body').innerText(),(passed||active)?'Accepted':'Please sign in');
            await c.close();
        }
        console.log('PASS native LuCI form: HTTP and HTTPS GL entry, correct/incorrect/empty input, existing session, nonstandard port, normal GL button.');
    } finally {await browser.close();}
})().catch(err=>{console.error(err);process.exitCode=1;});
