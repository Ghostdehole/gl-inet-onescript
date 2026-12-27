// Run the shipped view in Chromium without granting it a real router session.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert/strict');
const {chromium} = require('playwright');
const source=fs.readFileSync(path.join(__dirname,'../personal/rules/luci/overview.js'),'utf8');
const cssDir=process.argv[2];
const themeCSS=cssDir?['base','admin'].map(k=>fs.readFileSync(path.join(cssDir,k+'.css'),'utf8')).join('\n'):'';
const options={block_foreign_quic:false,reject_foreign_stun:false,firefox_canary:true,extra_ads:false,
    triple_dns:true,startup_guard:false,balanced_filter:false,phishing_active:false,
    encrypted_dns_cn:'direct',encrypted_dns_world:'proxy',encrypted_dns_853:'proxy'};
const state={active:true,options,defaults:options,revision:'1'.repeat(24),mode:'tproxy',tcp:'tproxy',
    installed:'rules-202612112204-00188fcced15',previous:'rules-202612102204-000000000000',
    selected:true,attached:true,intact:true,pending:false,recoveryPending:false,corePending:false,applyPending:false,
    has_bundle:true,scheduled:true,core:'1.14.9',routes:187,dns:382,total:1327,assets:1268};
(async()=>{
    const browser=await chromium.launch({headless:true,executablePath:process.env.MT_BROWSER||undefined});
    try{
        for(const w of (themeCSS?[1400,1024,390,320]:[1400,390])){
            const page=await browser.newPage({viewport:{width:w,height:w>500?1000:844}});
            const errors=[];page.on('pageerror',e=>errors.push(e.message));
            await page.route('**/*',route=>route.abort());
            await page.setContent('<!doctype html><html lang="zh" data-argon-mode="light"><meta charset="UTF-8">'+
                '<body class="lang_zh-cn logged-in" data-page="admin-services-mt3600be_routing">'+
                '<div class="main"><div class="main-left"><div class="sidenav-header"><a class="brand">GL MT3600BE</a></div></div>'+
                '<div class="main-right"><header class="bg-primary"><div class="fill"><div class="container"></div></div></header>'+
                '<main id="maincontent"><div class="container"><div id="view"></div></div></main></div></div></body></html>');
            await page.addStyleTag({content:themeCSS||'body{background:#f4f6f9;font-family:system-ui;margin:15px}button{font-family:inherit}'});
            await page.evaluate(({source,state})=>{
                const rpc={declare:spec=>async(...args)=>{
                    if(spec.method==='status'){
                        if(window.failRead)throw Error('synthetic status error');
                        if(window.blockRead)await new Promise(resolve=>{window.releaseRead=resolve;});
                        return structuredClone(state);
                    }
                    if(window.loseAck)throw Error('synthetic submission timeout');
                    if(window.noRecord)return {id:'c'.repeat(16)};
                    if(window.rejectSubmit)return {error:window.rejectSubmit};
                    const [op,rev,bits,mode]=args;
                    window.last={op,rev,bits,mode};
                    if(op==='apply'){
                        if (!/^[01]{8}[012][01]{2}$/.test(bits)) throw Error('invalid policy');
                        const names=['proxy','reject','direct'];
                        Object.keys(state.options).forEach((key,i)=>state.options[key]=i<8 ? bits[i]==='1' : names[bits[i]]);
                        state.mode=state.tcp=mode;
                        state.routes+=2;
                    }
                    state.job={id:'a'.repeat(16),op,code:'success',stamp:1700000000};
                    return {id:state.job.id};
                }};
                const ui={showModal:(_,nodes)=>{const d=document.createElement('dialog');d.append(...nodes);document.body.append(d);d.showModal();},
                    hideModal:()=>document.querySelector('dialog').remove()};
                const view=new Function('view','rpc','ui','L',source)({extend:o=>o},rpc,ui,{url:(...paths)=>'/'+paths.join('/'),hasViewPermission:()=>!window.readOnly});
                window.showState=data=>document.querySelector('#view').replaceChildren(view.render(data));
                window.loadView=async()=>window.showState(await view.load());
                window.mount=(overrides={})=>window.showState({...structuredClone(state),...overrides});
                window.mount();
            },{source,state:JSON.parse(JSON.stringify(state))});
            const byName=name=>page.getByRole('button',{name,exact:true});
            const quic=page.getByRole('switch',{name:'阻断海外 QUIC'});
            const refresh=byName('刷新状态');
            const badge=page.locator('.rr-top .rr-chip');
            await page.evaluate(()=>{window.failRead=true;return window.loadView();});
            assert.equal(await badge.innerText(),'状态未知','a failed RPC does not establish an inactive service');
            assert.ok(await page.getByText(/暂时无法联系后台/).isVisible());
            assert.equal(await byName('保存并应用').count(),0);
            await page.evaluate(()=>{window.failRead=false;});
            await refresh.click();
            assert.ok(await quic.isEnabled());
            for(const invalid of [null,{revision:''},{mode:'unknown'},{options:{}},{pending:undefined},{job:{code:'running'}}]){
                await page.evaluate(data=>data===null?window.showState(null):window.mount(data),invalid);
                assert.equal(await badge.innerText(),'状态未知');
                assert.equal(await byName('保存并应用').count(),0);
                assert.ok(await refresh.isEnabled());
            }
            await page.evaluate(()=>{window.blockRead=true;window.mount();});
            await refresh.click();await page.waitForFunction(()=>!!window.releaseRead);
            assert.ok(await quic.isDisabled() && await refresh.isDisabled(),'a slow refresh must not erase newer edits');
            await page.evaluate(()=>{window.blockRead=false;window.releaseRead();});
            await page.waitForFunction(()=>!document.querySelector('[data-refresh]').disabled);
            assert.ok(await quic.isEnabled());
            await page.evaluate(()=>{window.failRead=true;});
            await refresh.click();
            assert.equal(await badge.innerText(),'状态未知');
            assert.ok(await refresh.isEnabled() && await quic.isDisabled() && await byName('更新并应用').isDisabled());
            await page.evaluate(()=>{window.failRead=false;});
            await refresh.click();
            await page.evaluate(()=>{window.rejectSubmit='busy';});
            await quic.click();await byName('保存并应用').click();
            assert.ok(await page.getByText(/另一个操作/).isVisible());
            assert.equal(await quic.getAttribute('aria-checked'),'true');
            assert.ok(await byName('撤销').isEnabled() && await byName('保存并应用').isEnabled());
            assert.ok(await byName('检查更新').isDisabled());
            await byName('撤销').click();
            assert.equal(await quic.getAttribute('aria-checked'),'false');
            await page.evaluate(()=>{window.rejectSubmit=null;});
            if(w===1400){
                await page.evaluate(()=>{window.loseAck=true;});
                await quic.click();await byName('保存并应用').click();
                await page.getByText(/提交结果未确认.*保留/).waitFor({timeout:6500});
                assert.equal(await quic.getAttribute('aria-checked'),'true');
                assert.ok(await byName('保存并应用').isEnabled());
                await byName('撤销').click();
                await page.evaluate(()=>{window.loseAck=false;window.noRecord=true;});
                await byName('检查更新').click();
                await page.getByText(/未找到本次任务记录/).waitFor({timeout:6500});
                await page.evaluate(()=>{window.noRecord=false;});
            }
            assert.ok(await page.getByText('启动入口未锁定',{exact:true}).isVisible());
            await page.evaluate(()=>window.mount({entryProtected:true}));
            assert.ok(await page.getByText('启动入口已锁定',{exact:true}).isVisible());
            assert.ok(await page.getByText(/尝试更新仍可能短暂重启服务/).isVisible());
            assert.equal(await page.getByRole('switch').count(),8);
            const group=name=>page.getByRole('group',{name,exact:true});
            const cn=group('国内公共加密 DNS'),world=group('海外公共加密 DNS'),other=group('未知 DoT / DoQ');
            const choose=(region,name)=>region.getByRole('button',{name,exact:true});
            const active=async(region,name)=>assert.equal(await choose(region,name).getAttribute('aria-pressed'),'true');
            assert.equal(await cn.getByRole('button').count(),3);
            for(const g of [world,other]) {
                assert.equal(await g.getByRole('button').count(),2);
                assert.equal(await choose(g,'直连').count(),0);
            }
            await active(cn,'直连');await active(world,'代理');await active(other,'代理');
            assert.ok(await page.getByText(/无法过滤查询内容/).isVisible());
            await choose(cn,'拦截').click();await active(cn,'拦截');await active(world,'代理');
            await choose(world,'拦截').click();await active(other,'代理');
            await choose(other,'拦截').click();
            assert.ok(await page.getByText(/3 项待应用/).isVisible());
            await byName('撤销').click();await active(cn,'直连');await active(world,'代理');await active(other,'代理');
            assert.equal(await page.getByRole('switch',{name:'PRO + TIF Mini + 秋风'}).getAttribute('aria-checked'),'false');
            assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'horizontal overflow');
            if(process.env.MT_IMAGES)await page.screenshot({path:path.join(process.env.MT_IMAGES,'policy-'+w+'.png'),fullPage:true});
            for(const [attr,scheme,dark] of [['dark','light',true],['normal','dark',true],['light','dark',false]]){
                await page.emulateMedia({colorScheme:scheme});
                const screen=await page.evaluate(attr=>{
                    document.documentElement.setAttribute('data-argon-mode',attr);
                    const bg=selector=>getComputedStyle(document.querySelector(selector)).backgroundColor;
                    const root=document.getElementById('mt-route');
                    const buttons=[...root.querySelectorAll('button')].map(b=>b.getBoundingClientRect());
                    return {header:bg('.rr-top'),card:bg('.rr-box'),overflow:root.scrollWidth>root.clientWidth+1,
                        visible:buttons.every(b=>b.width>0&&b.left>=-1&&b.right<=innerWidth+1)};
                },attr);
                assert.equal(screen.header,screen.card,'title must cover the Argon header stripe');
                assert.equal(screen.card,dark?'rgb(37, 43, 55)':'rgb(255, 255, 255)');
                assert.ok(!screen.overflow&&screen.visible,'controls clipped at '+w);
            }
            assert.ok(await byName('保存并应用').isDisabled());
            const balanced=page.getByRole('switch',{name:'PRO + TIF Mini + 秋风'});
            const phishing=page.getByRole('switch',{name:'活跃仿冒网站防护'});
            assert.equal(await phishing.getAttribute('aria-checked'),'false');
            await phishing.click();
            assert.equal(await phishing.getAttribute('aria-checked'),'true');
            assert.equal(await balanced.getAttribute('aria-checked'),'false');
            await byName('撤销').click();
            assert.equal(await balanced.getAttribute('aria-checked'),'false');
            await balanced.click();
            assert.equal(await balanced.getAttribute('aria-checked'),'true');
            assert.equal(await quic.getAttribute('aria-checked'),'false');
            await byName('撤销').click();
            assert.equal(await balanced.getAttribute('aria-checked'),'false');
            await quic.click();
            assert.equal(await quic.getAttribute('aria-checked'),'true');
            assert.ok(await byName('更新并应用').isDisabled());
            await byName('撤销').click();assert.equal(await quic.getAttribute('aria-checked'),'false');
            await byName('REDIRECT').click();await byName('撤销').click();
            await quic.press('Space');
            await choose(cn,'代理').click();await choose(world,'拦截').click();await choose(other,'拦截').click();
            await byName('保存并应用').click();
            assert.deepEqual(await page.evaluate(()=>window.last),{op:'apply',rev:state.revision,bits:'10101000011',mode:'tproxy'});
            await page.getByText(/完成，运行配置已核验/).waitFor({timeout:9000});
            assert.equal(await quic.getAttribute('aria-checked'),'true');
            await active(cn,'代理');await active(world,'拦截');await active(other,'拦截');
            await byName('恢复默认').click();assert.equal(await quic.getAttribute('aria-checked'),'false');
            await active(cn,'直连');await active(world,'代理');await active(other,'代理');
            assert.equal(await page.evaluate(()=>window.last.bits),'10101000011');
            await byName('撤销').click();
            await active(cn,'代理');await active(world,'拦截');await active(other,'拦截');
            await page.getByRole('switch',{name:'启动与故障保护'}).click();
            await byName('保存并应用').click();await byName('取消').click();await byName('撤销').click();
            await byName('回退规则').click();await byName('取消').click();
            await page.evaluate(()=>window.mount({active:false,attached:false,intact:false}));
            assert.ok(await quic.isDisabled());
            await page.getByText(/已暂停写入/).waitFor({timeout:3000});
            await page.evaluate(()=>window.mount({pending:true}));
            assert.ok(await quic.isDisabled());
            assert.ok(await page.getByText(/有未应用的改动/).isVisible());
            await page.evaluate(()=>window.mount({corePending:true,recoveryPending:true}));
            assert.ok(await page.getByText(/核心升级尚未确认/).isVisible());
            assert.ok(await quic.isDisabled() && await byName('更新并应用').isDisabled());
            await page.evaluate(options=>window.mount({corePending:true,filters:'balanced',options:{...options,balanced_filter:true}}),options);
            assert.ok(await quic.isDisabled() && await byName('更新并应用').isDisabled());
            assert.equal(await page.getByText('三合一已生效').count(),0);
            assert.equal(await badge.innerText(),'待核验');
            await page.evaluate(()=>window.mount({applyPending:true,recoveryPending:true,
                job:{id:'b'.repeat(16),op:'apply',code:'interrupted'},lastCheck:{stamp:1700000000,code:'success'}}));
            assert.ok(await page.getByText(/分流设置正在应用或恢复中.*control\.sh recover/).isVisible());
            assert.equal(await page.getByText(/update-release\.sh recover|最近一次计划检查/).count(),0);
            assert.ok(await quic.isDisabled() && await byName('回退规则').isDisabled());
            assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'apply recovery notice overflow');
            await page.evaluate(()=>window.mount({applyPending:true,recoveryPending:true,
                job:{id:'b'.repeat(16),op:'apply',code:'running',stamp:1700000000}}));
            assert.ok(await page.getByText(/请等待后台任务完成/).isVisible());
            assert.equal(await page.getByText(/\.sh recover/).count(),0);
            await page.evaluate(()=>window.mount({pending:true,recoveryPending:true,
                lastCheck:{stamp:1700000000,code:'success'},job:{id:'b'.repeat(16),op:'update',code:'guard'}}));
            assert.ok(await page.getByText(/上次规则切换仍待确认.*update-release.sh recover/).isVisible());
            assert.equal(await page.getByText(/有未应用的改动|最近一次计划检查|临时防护未确认解除/).count(),0);
            assert.ok(await quic.isDisabled() && await byName('更新并应用').isDisabled() && await byName('回退规则').isDisabled());
            assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'recovery notice overflow');
            for(const [code,message] of [['guard',/临时防护未确认解除/],['recovery',/未能确认规则及服务已恢复/]]) {
                await page.evaluate(code=>window.mount({lastCheck:{stamp:1700000000,code}}),code);
                assert.ok(await page.getByText(message).isVisible());
            }
            await page.evaluate(()=>window.mount({active:false,installed:null,previous:null,has_bundle:false}));
            assert.ok(await byName('安装规则').isEnabled());assert.ok(await quic.isDisabled());
            await page.evaluate(()=>window.mount({paused:true}));
            assert.ok(await byName('恢复更新').isEnabled());
            await page.evaluate(defaults=>window.mount({native:true,filters:'expired_pending',
                options:{...defaults,balanced_filter:true}}),options);
            assert.ok(await page.getByText('云端原生 SRS').isVisible());
            assert.ok(await page.getByText(/TIF 不在有效期/).isVisible());
            for (const [phishing,expected] of [['active','仿冒防护 · 12,345'],['absent','当前版本未配套仿冒名单'],
                ['expired','仿冒防护已暂停'],['expired_pending','旧名单仍在内存中']]) {
                await page.evaluate(data=>window.mount(data),{phishing,phish_count:12345,options:{...options,phishing_active:true}});
                assert.ok(await page.getByText(expected).isVisible());
            }
            await page.evaluate(()=>window.mount({job:{id:'b'.repeat(16),op:'apply',code:'restored'}}));
            assert.ok(await page.getByText(/应用失败，已恢复/).isVisible());
            await page.evaluate(()=>{window.readOnly=true;window.mount();});
            assert.ok(await quic.isDisabled());assert.ok(await byName('更新并应用').isDisabled());
            assert.ok(await choose(world,'代理').isDisabled());
            await page.evaluate(()=>window.mount({options:{}}));
            assert.ok(await page.getByText(/页面与后台版本不同/).isVisible());
            assert.equal(await byName('保存并应用').count(),0);
            assert.deepEqual(errors,[]);
            await page.close();
        }
        console.log('PASS LuCI desktop/mobile, light/dark, 8 switches, 3 independent DNS policies, draft, undo, save, reload, expiry, rollback, resume and permission states');
    }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1});
