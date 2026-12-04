const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');
const os = require('node:os');
const http = require('node:http');
const https = require('node:https');
const { execFileSync } = require('node:child_process');
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');

const root = path.join(__dirname, '..');
const text = name => fs.readFileSync(path.join(root, name), 'utf8');
const patch = text('gl-login-fix/patch.lua');
const old = part => patch.match(new RegExp("local " + part + " = '([^'\\n]+)'"))[1];
const secret = 'Fixture +:&= /测试';
const native = '/cgi-bin/luci/';
const bridgePath = '/luci-static/resources/mt3600be-luci-login.html';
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

async function checkDefaultTrust(browser, secured, setFixture) {
    const plainEntry = 'http://router.test:8080' + native;
    const secureOrigin = 'https://router.test:8443';
    const calls = [];
    let tlsConnections = 0;
    const onTlsConnection = () => { tlsConnections++; };
    secured.on('connection', onTlsConnection);
    setFixture(async (req, res) => {
        const url = new URL(req.url, (req.socket.encrypted ? 'https://' : 'http://') + req.headers.host);
        if (url.pathname === '/favicon.ico') { res.writeHead(204); res.end(); return; }
        calls.push([req.method, url.href]);
        res.setHeader('Content-Type', 'text/html; charset=utf-8');
        if (url.href === plainEntry && req.method === 'GET') {
            res.writeHead(403);
            res.end('<form method="post"><input name="luci_username"><input type="password" name="luci_password"><button>Login</button></form>');
        } else if (url.href === plainEntry && req.method === 'POST') {
            const chunks = [];
            for await (const chunk of req) chunks.push(chunk);
            const data = new URLSearchParams(Buffer.concat(chunks).toString('utf8'));
            assert.ok(data.get('luci_username') === 'root' && data.get('luci_password') === secret);
            res.end('Accepted');
        } else if (url.href === 'http://router.test/') {
            res.end(page);
        } else {
            res.writeHead(404); res.end();
        }
    });
    const direct = await browser.newContext();
    try {
        const tab = await direct.newPage();
        assert.equal((await tab.goto(plainEntry)).status(), 403);
        await tab.locator('[name=luci_username]').fill('root');
        await tab.locator('[name=luci_password]').fill(secret);
        await tab.getByRole('button', { name: 'Login' }).click();
        assert.equal(await tab.locator('body').innerText(), 'Accepted');
        assert.equal(tab.url(), plainEntry);
        assert.deepEqual(calls, [['GET', plainEntry], ['POST', plainEntry]]);
        assert.equal(tlsConnections, 0);
    } finally {
        await direct.close();
        secured.off('connection', onTlsConnection);
    }

    const strict = await browser.newContext();
    calls.length = 0;
    try {
        const certificateTab = await strict.newPage();
        await assert.rejects(certificateTab.goto(secureOrigin + native), /net::ERR_CERT_AUTHORITY_INVALID/);
        const tab = await strict.newPage();
        await tab.goto('http://router.test/#/login');
        await tab.locator('input').fill(secret);
        const [failed] = await Promise.all([
            strict.waitForEvent('requestfailed', req => req.url() === secureOrigin + bridgePath),
            tab.locator('#luci').click()
        ]);
        assert.equal(failed.failure().errorText, 'net::ERR_CERT_AUTHORITY_INVALID');
        assert.deepEqual(calls, [['GET', 'http://router.test/']]);
        assert.equal(await tab.locator('input').inputValue(), secret);
    } finally {
        await strict.close();
    }
    console.log('PASS default browser trust: direct HTTP 8080 native login makes no TLS connection; untrusted 8443 and the GL bridge fail certificate validation before credentials reach the server.');
}

(async()=>{
    // Route the original public ports to disposable loopback servers. Browser interception
    // would miss the cookie policy on LuCI's actual HTTP 302 redirect.
    const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'luci-browser-'));
    const key=path.join(tmp,'key.pem'), crt=path.join(tmp,'cert.pem');
    const openssl=process.env.OPENSSL_BIN || 'openssl';
    execFileSync(openssl,['req','-x509','-newkey','rsa:2048','-nodes','-days','1','-subj','/CN=router.test','-addext','subjectAltName=DNS:router.test','-keyout',key,'-out',crt],{stdio:'ignore'});
    let fixture=null;
    const handler=(req,res)=>{
        if(!fixture){res.writeHead(404);res.end();return;}
        Promise.resolve(fixture(req,res)).catch(err=>{res.writeHead(500);res.end();console.error(err);process.exitCode=1;});
    };
    const plain=http.createServer(handler), secured=https.createServer({key:fs.readFileSync(key),cert:fs.readFileSync(crt)}, handler);
    fs.unlinkSync(key);fs.unlinkSync(crt);fs.rmdirSync(tmp);
    await Promise.all([plain,secured].map(s=>new Promise(resolve=>s.listen(0,'127.0.0.1',resolve))));
    const maps=[80,8080,443,8443,9443].map(p=>'MAP router.test:'+p+' 127.0.0.1:'+(p===80||p===8080?plain:secured).address().port).join(',');
    let browser;
    try {
        browser=await chromium.launch({executablePath:process.env.EDGE_BIN,args:['--no-proxy-server','--host-resolver-rules='+maps]});
        await checkDefaultTrust(browser, secured, handler => { fixture = handler; });
        // The following contexts simulate an already-accepted fixture certificate.
        for(const [entry, typed, active, passed, port] of [
            ['http://router.test',secret,false,true,'8443'],
            ['https://router.test',secret,false,true,'8443'],
            ['http://router.test','invalid',false,false,'8443'],
            ['https://router.test','invalid',false,false,'8443'],
            ['http://router.test','',false,false,'8080'],
            ['https://router.test','',true,false,'8443'],
            ['https://router.test:9443',secret,false,false,'8443']
        ]){
            const c=await browser.newContext({ignoreHTTPSErrors:true});
            const calls=[];
            fixture=async(req,res)=>{
                const dest=new URL(req.url,(req.socket.encrypted?'https://':'http://')+req.headers.host);
                const respond=(code,body)=>{res.writeHead(code,{'content-type':'text/html; charset=utf-8'});res.end(body);};
                if(dest.pathname==='/favicon.ico'){respond(204,'');return;}
                assert.equal(dest.hostname,'router.test'); assert.equal(dest.search,'');
                if(dest.pathname=='/'){
                    respond(200,page);return;
                }
                if (dest.pathname === bridgePath) {
                    assert.equal(dest.origin,'https://router.test:8443');
                    assert.equal(req.method,'GET');
                    respond(200,text('gl-login-fix/https-login.html'));return;
                }
                if (dest.pathname===native+'admin') {
                    const cookie=(req.headers.cookie || '').split('; ').includes('session=test');
                    respond(cookie?200:403,cookie?'Accepted':'Please sign in');return;
                }
                assert.equal(dest.pathname,native);
                const chunks=[];
                for await (const chunk of req) chunks.push(chunk);
                const fields=new URLSearchParams(Buffer.concat(chunks).toString('utf8'));
                const correct=fields.get('luci_username')==='root'&&fields.get('luci_password')===secret;
                const accepted=active || correct;
                if (req.method==='POST') assert.equal(req.headers.origin,entry.startsWith('http:')?'https://router.test:8443':entry);
                calls.push({method:req.method,port:dest.port,scheme:dest.protocol,keys:[...fields.keys()],correct});
                if (accepted && req.method==='POST') {
                    res.writeHead(302,{location:native+'admin','set-cookie':'session=test; Path=/; Secure; HttpOnly; SameSite=Strict'});res.end();return;
                }
                respond(accepted?200:403,accepted?'Accepted':'Please sign in');
            };
            const tab=await c.newPage();
            await tab.goto(entry+'/#/login');
            await tab.locator('input').fill(typed);
            await tab.locator('#gl').click();
            assert.equal(await tab.title(),'GL only'); assert.equal(calls.length,0);
            const popup = entry.startsWith('http:') && typed ? tab.waitForEvent('popup') : null;
            await tab.locator('#luci').click();
            const result = popup ? await popup : tab;
            await result.waitForURL(passed ? '**/cgi-bin/luci/admin' : '**/cgi-bin/luci/');
            if (popup) assert.equal(await tab.locator('input').inputValue(), '');
            const mustPost=Boolean(typed)&&!new URL(entry).port;
            assert.deepEqual(calls,[{method:mustPost?'POST':'GET',port,
                scheme:mustPost || entry.startsWith('https')?'https:':'http:',
                keys:mustPost?['luci_username','luci_password']:[],correct:passed}]);
            assert.equal(await result.locator('body').innerText(),(passed||active)?'Accepted':'Please sign in');
            await c.close();
        }
        console.log('PASS native LuCI form: HTTP and HTTPS GL entry, correct/incorrect/empty input, existing session, nonstandard port, normal GL button.');
    } finally {
        if(browser) await browser.close();
        plain.close();secured.close();
    }
})().catch(err=>{console.error(err);process.exitCode=1;});
