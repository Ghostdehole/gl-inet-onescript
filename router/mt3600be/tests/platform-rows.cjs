'use strict';

// Run the shipped LuCI view and the firmware UCI client against an isolated RPC store.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const resolve = (...parts) => path.resolve(__dirname, ...parts);
const viewSource = fs.readFileSync(process.env.CATALOG_VIEW_JS || resolve('../personal/rules/luci/platform-catalog.js'), 'utf8');
const uciSource = fs.readFileSync(process.env.LUCI_UCI_JS, 'utf8');
const readJson = file => JSON.parse(fs.readFileSync(file, 'utf8'));
const realCatalog = process.env.CATALOG_JSON ? [
    ...(process.env.CATALOG_POLICY ? readJson(process.env.CATALOG_POLICY) : []),
    ...readJson(process.env.CATALOG_JSON)
].filter(item => !item.locked && !item.private) : null;
const moduleCandidates = [process.env.PLAYWRIGHT_MODULE, 'playwright', path.join(os.homedir(), '.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright')].filter(Boolean);
const playwright = moduleCandidates.map(name => { try { return require.resolve(name); } catch { return null; } }).find(Boolean);
if (!playwright) throw new Error('Install playwright or set PLAYWRIGHT_MODULE.');
const {chromium} = require(playwright);
const installedEdge = path.join(process.env['ProgramFiles(x86)'] || 'C:/Program Files (x86)', 'Microsoft/Edge/Application/msedge.exe');
const executablePath = process.env.BROWSER_PATH || (fs.existsSync(installedEdge) ? installedEdge : undefined);

async function mount(page, mode = 'normal', catalog = null) {
    await page.goto('about:blank');
    await page.evaluate(async ({viewSource, uciSource, mode, catalog}) => {
        const clone = x => JSON.parse(JSON.stringify(x));
        const section = (id, type, opts = {}) => ({'.name': id, '.type': type, ...opts});
        const rule = (id, label) => section(id, 'shunt_rules', {group: 'CN', remarks: label});
        let rows = [
            section('global0','global',{node:'Shunt',flush_set:'0'}),
            section('Shunt','nodes',{protocol:'_shunt',type:'sing-box',shunt_group:'CN',default_node:'ISP',CN:'_direct',
                PfGoogle:'_default',PfYoutube:'HY2',PfGoogleScholar:'missing',PfSteamDownloadCn:'_direct',
                PfSteamDownloadWorld:'ISP',pfc_PfYoutube:'HY2',pfg_Google:'_default'}),
            section('HY2','nodes',{remarks:'High throughput',address:'example.invalid',protocol:'hysteria2'}),
            section('ISP','nodes',{remarks:'ISP test',address:'example.invalid',protocol:'vless'}),
            rule('WorldFirst','WorldFirst'),rule('DirectFront','DirectFront'),rule('PfMid','Middle'),
            rule('PfYoutube','YouTube'),rule('ProxyFront','ProxyFront'),rule('CN','CN')
        ];
        const sample = (id,label,rank) => ({id, label, rank, position:'before_proxyfront',domains:['domain:'+id+'.example'],ips:[],aliases:[]});
        const services = catalog || [sample('PfGoogle','Google',30),sample('PfYoutube','YouTube',8),
            sample('PfGoogleGemini','Gemini',2),sample('PfGoogleScholar','Scholar',3),
            sample('PfSteam','Steam',40),sample('PfSteamDownloadCn','Steam 大陆下载',4),
            sample('PfAppleIntelligence','Apple Intelligence',36),sample('PfAdsSafe','广告与跟踪',13),
            sample('PfSteamDownloadWorld','Steam 全球下载',5),sample('PfFirst','First',0),sample('PfMid','Middle',1),
            sample('PfLater','Later',2),sample('PfUnsafe','<img src=x>',10),sample('PfHulu','Hulu',11),
            {...sample('PfOptPuaDown','下载器分发',5),position:'before_world',domains:['full:dl.example']},
            {...sample('PfOptDepotPc','整站',6),position:'before_world',domains:['domain:example.org']},
            ...Array.from({length:65},(_,i)=> sample('PfOther'+i,'Other '+i,10+i))];
        if (mode === 'conflict') rows.push(section('PfLater','nodes',{remarks:'Existing unrelated node'}));
        if (mode === 'bad-cn') rows[1].CN = '_default';
        if (mode === 'bad-default') rows[1].default_node = 'missing';
        if (mode === 'unsupported-filter') rows.find(r=>r['.name']==='PfYoutube').port = '443';
        if (mode === 'legacy-lock') Object.assign(rows[1],{PfLocalDirect:'_blackhole',PfAdsSafe:'_direct'});
        if (mode === 'explicit-off') rows.push(rule('PfAppleIntelligence','Apple Intelligence'));
        const index = () => rows.forEach((r, i) => { r['.index'] = i; });
        const byId = id => rows.find(row => row['.name'] === id);
        index();
        let delta = {};
        const writes = [];
        let applied = 0;
        const original = clone(rows);
        const ledger = (method, conf, id, data) => {
            writes.push([method, id]);
            (delta[conf] ||= []).push([method, id, data || '']);
        };
        const rpc = {declare: spec => async (conf, id, a, b) => {
            switch (spec.method) {
            case 'get':
                if (mode === 'uci-error') throw Error('synthetic UCI error');
                return Object.fromEntries(rows.map(row => [row['.name'], clone(row)]));
            case 'changes':
                if (mode === 'slow-check') await new Promise(resolve=>{window.finishCheck=resolve;});
                return clone(delta);
            case 'add': ledger('add',conf,a);
                rows.push(section(a,id,clone(b))); index(); return a;
            case 'set': ledger('set',conf,id); Object.assign(byId(id),clone(a));
                if (mode === 'partial') throw new Error('synthetic RPC interrupted');
                if (mode === 'concurrent-after') byId('HY2').remarks = 'external edit';
                return 0;
            case 'delete': ledger('delete',conf,id);
                if (a) for (const k of a) delete byId(id)[k];
                else rows = rows.filter(r => r['.name'] !== id);
                index(); return 0;
            case 'order': ledger('order',conf,'order'); rows=id.map(key=>byId(key)); index(); return 0;
            default: throw new Error('Unexpected RPC '+spec.method);
            }
        }};
        const uci = Function('rpc','baseclass',uciSource)(rpc,{extend:x=>x});
        uci.__init__();
        const ui = {changes:{init:async()=>{},apply:checked=>{
            if (checked!==true) throw new Error('Unchecked apply');
            if (mode==='apply-failed') return Promise.reject(new Error('synthetic apply error'));
            applied++; delta={};
        }}};
        // The firmware's DOM helper renders a scalar child as HTML, array strings as text.
        const E = (tag,attrs,children) => {
            const el=document.createElement(tag);
            for (const [k,v] of Object.entries(attrs||{})) el.setAttribute(k,v);
            if (Array.isArray(children)) el.append(...children);
            else if (children instanceof Node) el.append(children);
            else if (children!=null) el.innerHTML=String(children);
            return el;
        };
        const request={get:async()=>({
            ok:mode!=='http-error',
            json:()=>{if (mode==='bad-json') throw Error('synthetic JSON error');return services;}
        })};
        const api=Function('view','uci','ui','request','L','E',viewSource)(
            {extend:x=>x},uci,ui,request, {hasViewPermission:()=>mode!=='readonly',url:(...p)=>p.join('/'),resource:x=>x},E);
        document.body.append(api.render(await api.load()));
        window.testState=()=>({rows:clone(rows),writes:clone(writes),applied,original});
        window.foreign=key=>{ delta[key]=[['set','unrelated','x','1']]; };
        window.drift=()=>{byId('global0').node='Other';};
    },{viewSource,uciSource,mode,catalog});
}

async function main() {
    const browser = await chromium.launch({executablePath});
    try {
        const page = await browser.newPage({offline:true,viewport:{width:1280,height:850}});
        const errors=[];
        page.on('pageerror', e=>errors.push(e.message));
        const row = id => page.locator('select[data-rule-id="'+id+'"]');
        const query = page.getByRole('searchbox');
        const save = page.getByRole('button',{name:'保存并应用'});
        const alert = page.getByRole('alert');
        const state = () => page.evaluate(()=>window.testState());
        const scope = page.getByLabel('显示范围');
        const matches = page.locator('.pfc-tools [role="status"]');
        await mount(page);
        await query.fill('Scholar');await row('PfGoogleScholar').selectOption('ISP');
        await query.fill('YouTube');await row('PfYoutube').selectOption('ISP');
        await query.fill('');await scope.selectOption('edited');
        assert.equal(await row('PfGoogleScholar').inputValue(),'ISP');
        assert.equal(await row('PfGoogleScholar').locator('option[value="missing"]').count(),1,
            'a legacy outbound must remain available for undo after a filter change');
        await row('PfGoogleScholar').selectOption('missing');
        assert.equal(await row('PfGoogleScholar').count(),0);
        assert.equal(await matches.innerText(),'找到 1 项服务');
        await row('PfYoutube').selectOption('HY2');
        assert.equal(await matches.innerText(),'找到 0 项服务');
        assert.ok(await save.isDisabled());
        await scope.selectOption('set');await query.fill('YouTube');
        await row('PfYoutube').selectOption('');
        assert.equal(await matches.innerText(),'找到 0 项服务');
        await scope.selectOption('edited');assert.equal(await row('PfYoutube').inputValue(),'');
        await scope.selectOption('all');await query.fill('影视与直播');
        assert.equal(await row('PfHulu').count(),1,'find a brand member by its secondary topic exactly once');
        assert.equal(await page.locator('[data-family=Disney] select').count(),1);
        assert.equal((await state()).writes.length,0);
        await mount(page,'slow-check');await query.fill('YouTube');await row('PfYoutube').selectOption('ISP');
        await page.evaluate(()=>window.foreign('network'));
        await save.click();await page.waitForFunction(()=>!!window.finishCheck);
        assert.ok(await row('PfYoutube').isDisabled(),'lock visible choices while validating');
        await query.fill('Steam');assert.ok(await row('PfSteam').isDisabled());
        await page.evaluate(()=>window.finishCheck());await page.waitForFunction(()=>!document.querySelector('.pfc-save').disabled);
        assert.ok(await row('PfSteam').isEnabled(),'unlock rows created during failed validation');
        await query.fill('YouTube');assert.equal(await row('PfYoutube').inputValue(),'ISP');
        assert.equal((await state()).writes.length,0);
        await mount(page,'apply-failed');await query.fill('YouTube');await row('PfYoutube').selectOption('ISP');
        await save.click();await page.getByText(/synthetic apply error/).waitFor({timeout:2000});
        assert.ok(await save.isDisabled() && await row('PfYoutube').isDisabled());
        assert.equal((await state()).applied,0);
        const one={id:'PfDemo',label:'Demo',rank:1,position:'before_cn',domains:['full:demo.example'],ips:[]};
        for (const [mode,catalog] of [['uci-error'],['http-error'],['bad-json'],['normal',{}],['normal',[null]],
                ['normal',[one,one]],['normal',[{...one,domains:{}}]],['normal',[{...one,private:true}]]]) {
            await mount(page,mode,catalog);
            assert.match(await alert.innerText(),/读取|无效/);
            assert.equal(await save.count(),0);
            assert.equal((await state()).writes.length,0);
        }
        await mount(page,'normal',[]);
        assert.ok(await page.getByText(/尚无可用服务/).isVisible());
        assert.equal(await page.getByRole('link',{name:'分流增强'}).getAttribute('href'),'admin/services/mt3600be_routing');
        assert.equal(await save.count(),0);
        await mount(page);
        assert.equal(await page.locator('details[open]').count(),0);
        await page.locator('[data-family="Google"] summary').click();
        assert.equal(await row('PfYoutube').inputValue(),'HY2');
        assert.equal(await row('PfGoogle').inputValue(),'_default');
        assert.equal(await row('PfGoogleGemini').inputValue(),'');
        assert.equal(await row('PfGoogleScholar').inputValue(),'missing');
        assert.match(await row('PfGoogleScholar').locator('option:checked').innerText(),/现有出站/);
        assert.equal(await page.getByRole('checkbox').count(),0);
        assert.equal(await save.isDisabled(),true);
        await query.fill('Steam');
        assert.deepEqual(await page.locator('[data-family="Steam"] select').evaluateAll(ds=>ds.map(d=>d.dataset.ruleId)),
            ['PfSteam','PfSteamStore','PfSteamCommunity','PfSteamDownloadCn','PfSteamDownloadWorld']);
        for (const id of ['PfSteamStore','PfSteamCommunity']) {
            assert.equal(await row(id).inputValue(),'_default');
            assert.match(await row(id).locator('option:checked').innerText(),/发布默认/);
        }
        await row('PfSteamDownloadCn').selectOption('HY2');
        await query.fill('YouTube'); await row('PfYoutube').selectOption('ISP');
        await query.fill('');
        await page.getByLabel('显示范围').selectOption('edited');
        assert.deepEqual(await page.locator('select[data-rule-id]').evaluateAll(ds=>ds.map(d=>d.dataset.ruleId).sort()),
            ['PfSteamDownloadCn','PfYoutube']);
        await query.fill('YouTube');
        await page.getByRole('button',{name:'撤销本页更改'}).click();
        assert.equal(await row('PfYoutube').inputValue(),'HY2');
        assert.equal((await state()).writes.length,0);
        await query.fill('Other'); await page.getByRole('button',{name:'下一页'}).click();
        assert.equal(await row('PfOther24').count(),1);
        await query.fill('<img'); assert.equal(await page.locator('.pfc-name img').count(),0);
        await query.fill('nothere'); assert.equal(await row('PfFirst').count(),0);
        assert.match(await page.locator('.pfc-empty').innerText(),/没有找到/);
        await query.fill('First'); await row('PfFirst').selectOption('ISP');
        await query.fill('Later'); await row('PfLater').selectOption('_direct');
        await query.fill('YouTube'); await row('PfYoutube').selectOption('');
        await save.click(); await page.waitForFunction(()=>window.testState().applied===1);
        let result=await state();
        const ids=result.rows.map(r=>r['.name']);
        assert.ok(ids.indexOf('PfFirst')<ids.indexOf('PfMid'));
        assert.ok(ids.indexOf('PfMid')<ids.indexOf('PfLater'));
        assert.ok(ids.indexOf('PfLater')<ids.indexOf('PfYoutube'));
        assert.ok(ids.indexOf('PfYoutube')<ids.indexOf('ProxyFront'));
        const shunt=result.rows.find(r=>r['.name']==='Shunt');
        assert.equal(shunt.PfLater,'_direct');assert.equal(shunt.PfFirst,'ISP');assert.equal(shunt.PfYoutube,undefined);
        assert.equal(shunt.PfSteamDownloadCn,'_direct');assert.equal(shunt.PfSteamDownloadWorld,'ISP');
        assert.equal(shunt.pfc_PfYoutube,'HY2');assert.equal(shunt.pfg_Google,'_default');assert.equal(shunt.PfGoogle,'_default');
        assert.equal(result.rows.find(r=>r['.name']==='PfLater').domain_list,'domain:PfLater.example');
        await mount(page);
        for (const id of ['PfSteamStore','PfSteamCommunity','PfAppleIntelligence']) {
            await query.fill(id.slice(2));
            assert.equal(await row(id).inputValue(),'_default');
            assert.match(await row(id).locator('option:checked').innerText(),/发布默认/);
            await row(id).selectOption('');
        }
        await query.fill('YouTube'); await row('PfYoutube').selectOption('');
        assert.equal((await state()).writes.length,0);
        await save.click(); await page.waitForFunction(()=>window.testState().applied===1);
        result=await state();
        for (const id of ['PfSteamStore','PfSteamCommunity','PfAppleIntelligence']) {
            assert.equal(result.rows.find(r=>r['.name']===id)['.type'],'shunt_rules');
            assert.equal(result.rows.find(r=>r['.name']==='Shunt')[id],undefined);
            assert.ok(result.rows.findIndex(r=>r['.name']===id)<result.rows.findIndex(r=>r['.name']==='ProxyFront'));
        }
        assert.equal(result.rows.find(r=>r['.name']==='Shunt').PfYoutube,undefined);
        await mount(page,'explicit-off');await query.fill('Apple');
        assert.equal(await row('PfAppleIntelligence').inputValue(),'');
        await row('PfAppleIntelligence').selectOption('_default');
        await save.click();await page.waitForFunction(()=>window.testState().applied===1);
        assert.equal((await state()).rows.find(r=>r['.name']==='Shunt').PfAppleIntelligence,'_default');
        await mount(page,'legacy-lock');await query.fill('AdsSafe');
        assert.deepEqual(await row('PfAdsSafe').locator('option').evaluateAll(opts=>opts.map(o=>o.value)),['','_blackhole']);
        assert.equal(await row('PfAdsSafe').inputValue(),'_blackhole');
        assert.match(await page.locator('.pfc').innerText(),/固定策略冲突/);
        assert.equal((await state()).writes.length,0);
        for (const mode of ['bad-cn','bad-default','unsupported-filter']) {
            await mount(page,mode); await query.fill('First');await row('PfFirst').selectOption('ISP');
            await save.click();await page.waitForFunction(()=>document.querySelector('[role=alert]').textContent.length>0);
            result=await state();assert.equal(result.applied,0);assert.equal(result.writes.length,0);
        }
        for (const mode of ['external-pw','external-network','baseline','conflict','concurrent-after','partial']) {
            await mount(page,mode);
            await query.fill('First'); await row('PfFirst').selectOption('ISP');
            await query.fill('Later'); await row('PfLater').selectOption('HY2');
            if (mode.startsWith('external-')) await page.evaluate(key=>window.foreign(key),mode==='external-pw'?'passwall2':'network');
            if (mode==='baseline') await page.evaluate(()=>window.drift());
            await save.click(); await page.waitForFunction(()=>document.querySelector('[role=alert]').textContent.length>0);
            assert.ok((await alert.innerText()).length>0);
            result=await state(); assert.equal(result.applied,0);
            if (['external-pw','external-network','baseline','conflict'].includes(mode)) assert.equal(result.writes.length,0, mode);
            else assert.ok(result.writes.length>0,mode);
        }
        await mount(page);
        await scope.selectOption('security');
        assert.equal(await page.locator('details[open]').count(),0);
        assert.equal(await page.locator('.pfc-group').count(),2);
        await query.fill('dl.example');
        assert.equal(await row('PfOptPuaDown').count(),1);
        assert.equal(await row('PfYoutube').count(),0);
        assert.deepEqual(await row('PfOptPuaDown').locator('option').evaluateAll(x=>x.map(o=>o.value)),['','_blackhole']);
        await page.locator('.pfc-hosts summary').click();
        assert.match(await page.locator('.pfc-hosts').innerText(),/dl\.example/);
        assert.equal((await state()).writes.length,0);
        await row('PfOptPuaDown').selectOption('_blackhole');
        await save.click(); await page.waitForFunction(()=>window.testState().applied===1);
        result=await state();
        const selected=result.rows.find(r=>r['.name']==='Shunt');
        assert.equal(selected.PfOptPuaDown,'_blackhole');
        assert.equal(selected.PfOptDepotPc,undefined);
        assert.equal(selected.PfYoutube,'HY2');
        assert.equal(result.rows.find(r=>r['.name']==='PfOptPuaDown').domain_list,'full:dl.example');
        assert.ok(result.rows.findIndex(r=>r['.name']==='PfOptPuaDown') < result.rows.findIndex(r=>r['.name']==='WorldFirst'));
        await mount(page,'readonly'); await query.fill('YouTube'); assert.equal(await row('PfYoutube').isDisabled(),true);
        if (realCatalog) {
            await mount(page,'normal',realCatalog);
            if(process.env.CATALOG_CSS) {
                await page.route('**/*', r=>r.abort());
                const directory=process.env.CATALOG_CSS;
                const theme=['base','admin'].map(k=>fs.readFileSync(path.join(directory,k+'.css'),'utf8')).join('\n');
                await page.evaluate(()=>{
                    document.documentElement.lang='zh';
                    document.documentElement.setAttribute('data-argon-mode','light');
                    document.body.className='lang_zh-cn logged-in';
                    document.body.style.padding='16px';
                });
                await page.addStyleTag({content:theme});
            }
            assert.equal(await page.locator('details[open]').count(),0);
            const visible = await page.evaluate(limit=>{
                const ids=[];
                const collect=root=>ids.push(...Array.from(root.querySelectorAll('select[data-rule-id]'),s=>s.dataset.ruleId));
                for(const group of document.querySelectorAll('details.pfc-group')) {
                    group.open=true;group.dispatchEvent(new Event('toggle'));
                    collect(group);
                    group.open=false;group.dispatchEvent(new Event('toggle'));
                }
                while(ids.length<=limit) {
                    const section=document.querySelector('section.pfc-group');
                    if(!section)break;
                    collect(section);
                    const next=section.querySelector('nav button:last-child');
                    if(!next || next.disabled)break;
                    if(!section.querySelector('select[data-rule-id]'))throw Error('empty catalogue page');
                    next.click();
                }
                return ids.sort();
            },realCatalog.length+2);
            const expected=new Set(realCatalog.map(r=>r.id));
            if(expected.has('PfSteam'))for(const id of ['PfSteamStore','PfSteamCommunity'])expected.add(id);
            assert.deepEqual(visible,[...expected].sort(),'each service belongs to exactly one group or page');
            if (realCatalog.some(r=>r.id.startsWith('PfOpt'))) {
                await scope.selectOption('security');
                assert.equal(await page.locator('details[open]').count(),0);
                await query.fill('PfOpt'.slice(2));
                const ids=await page.locator('select[data-rule-id]').evaluateAll(a=>a.map(e=>e.dataset.ruleId));
                assert.deepEqual(ids.sort(),realCatalog.filter(r=>r.id.startsWith('PfOpt')).map(r=>r.id).sort());
                await query.fill('www.360.cn');
                assert.equal(await row('PfOptQihooHome').count(),1);
                await query.fill(''); await scope.selectOption('all');
            }
            await query.fill('Claude'); assert.equal(await row('PfAnthropic').count(),1);
            await query.fill('PSN'); assert.equal(await row('PfPlaystation').count(),1);
            await query.fill('Steam');
            assert.equal(await row('PfSteamDownloadCn').count(),1);
            assert.equal(await row('PfSteamDownloadWorld').count(),1);
            await query.fill(''); assert.match(await page.locator('.pfc-tools [role="status"]').innerText(),/共 \d+ 项服务/);
            assert.ok(await page.locator('select').count()<100);
            assert.equal(await page.locator('details[open]').count(),0);
            assert.equal((await state()).writes.length,0);
            if(process.env.MT_IMAGES) await page.screenshot({path:path.join(process.env.MT_IMAGES,'platform.png')});
        }
        await page.setViewportSize({width:390,height:844});
        if(process.env.MT_IMAGES) await page.screenshot({path:path.join(process.env.MT_IMAGES,'platform-mobile.png')});
        if (realCatalog) {
            await query.fill('Steam');
            assert.equal(await row('PfSteamDownloadCn').count(),1);
            if(process.env.MT_IMAGES) await page.screenshot({path:path.join(process.env.MT_IMAGES,'steam-mobile.png')});
        }
        if (realCatalog && realCatalog.some(r=>r.id==='PfOptNavZip')) {
            await query.fill('OptNavZip');
            await page.locator('.pfc-hosts summary').first().click();
            if(process.env.MT_IMAGES) await page.screenshot({path:path.join(process.env.MT_IMAGES,'security-mobile.png')});
        }
        assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
        assert.deepEqual(errors,[]);
        console.log('PASS real LuCI UCI + browser: brand/row order, old values, distinct Steam downloads, undo, 24-row pagination, safe labels, checked apply, new-rule order with simultaneous deletion, fail-closed on conflicts and partial saves, read-only/mobile' + (realCatalog ? ', catalogue '+realCatalog.length+' entries' : '') + '.');
    } finally {await browser.close();}
}
main().catch(e=>{console.error(e);process.exitCode=1;});
