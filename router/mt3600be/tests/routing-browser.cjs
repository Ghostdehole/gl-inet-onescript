// Run the shipped view in Chromium without granting it a real router session.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert/strict');
const {chromium} = require('playwright');
const source=fs.readFileSync(path.join(__dirname,'../personal/rules/v2/overview.js'),'utf8');
const options={block_foreign_quic:false,reject_foreign_stun:false,block_encrypted_dns:true,
    firefox_canary:true,extra_ads:false,triple_dns:true,startup_guard:false};
const state={active:true,options,defaults:options,revision:'1'.repeat(24),mode:'tproxy',tcp:'tproxy',
    installed:'rules-202612112204-00188fcced15',previous:'rules-202612102204-000000000000',
    selected:true,attached:true,v2:true,scheduled:true,core:'1.14.9',routes:187,dns:382,total:1327,assets:1268};
(async()=>{
    const browser=await chromium.launch({headless:true,executablePath:process.env.MT_BROWSER||undefined});
    try{
        for(const w of [1400,390]){
            const page=await browser.newPage({viewport:{width:w,height:w>500?1000:844}});
            const errors=[];page.on('pageerror',e=>errors.push(e.message));
            await page.setContent('<html lang="zh"><meta charset="UTF-8"><style>body{background:#f4f6f9;font-family:system-ui,"Microsoft YaHei";margin:15px}button{font-family:inherit}</style><main></main></html>');
            await page.evaluate(({source,state})=>{
                const rpc={declare:spec=>async(...args)=>{
                    if(spec.method==='status')return structuredClone(state);
                    const [op,rev,bits,mode]=args;
                    window.last={op,rev,bits,mode};
                    if(op==='apply'){
                        Object.keys(state.options).forEach((key,i)=>state.options[key]=bits[i]==='1');
                        state.mode=state.tcp=mode;
                        state.routes+=2;
                    }
                    state.job={id:'a'.repeat(16),op,code:'success',stamp:1700000000};
                    return {id:state.job.id};
                }};
                const ui={showModal:(_,nodes)=>{const d=document.createElement('dialog');d.append(...nodes);document.body.append(d);d.showModal();},
                    hideModal:()=>document.querySelector('dialog').remove()};
                const view=new Function('view','rpc','ui','L',source)({extend:o=>o},rpc,ui,{url:(...paths)=>'/'+paths.join('/')});
                window.mount=(overrides={})=>document.querySelector('main').replaceChildren(view.render({...structuredClone(state),...overrides}));
                window.mount();
            },{source,state:JSON.parse(JSON.stringify(state))});
            const byName=name=>page.getByRole('button',{name,exact:true});
            const quic=page.getByRole('switch',{name:'阻断海外 QUIC'});
            assert.equal(await page.getByRole('switch').count(),7);
            assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'horizontal overflow');
            if(process.env.MT_IMAGES)await page.screenshot({path:path.join(process.env.MT_IMAGES,'policy-'+w+'.png'),fullPage:true});
            assert.ok(await byName('保存并应用').isDisabled());
            await quic.click();
            assert.equal(await quic.getAttribute('aria-checked'),'true');
            assert.ok(await byName('更新并应用').isDisabled());
            await byName('撤销').click();assert.equal(await quic.getAttribute('aria-checked'),'false');
            await byName('REDIRECT').click();await byName('撤销').click();
            await quic.press('Space');await byName('保存并应用').click();
            assert.deepEqual(await page.evaluate(()=>window.last),{op:'apply',rev:state.revision,bits:'1011010',mode:'tproxy'});
            await page.getByText(/完成，运行配置已核验/).waitFor({timeout:9000});
            assert.equal(await quic.getAttribute('aria-checked'),'true');
            await byName('恢复默认').click();assert.equal(await quic.getAttribute('aria-checked'),'false');
            await byName('撤销').click();
            await page.getByRole('switch',{name:'启动与故障保护'}).click();
            await byName('保存并应用').click();await byName('取消').click();await byName('撤销').click();
            await byName('回退规则').click();await byName('取消').click();
            await page.evaluate(()=>window.mount({active:false,attached:false,intact:false}));
            assert.ok(await quic.isDisabled());
            await page.getByText(/已暂停写入/).waitFor({timeout:3000});
            await page.evaluate(()=>window.mount({pending:true}));
            assert.ok(await quic.isDisabled());
            await page.evaluate(()=>window.mount({active:false,installed:null,previous:null,v2:false}));
            assert.ok(await byName('安装规则').isEnabled());assert.ok(await quic.isDisabled());
            await page.evaluate(()=>window.mount({paused:true}));
            assert.ok(await byName('恢复更新').isEnabled());
            await page.evaluate(()=>window.mount({job:{id:'b'.repeat(16),op:'apply',code:'restored'}}));
            assert.ok(await page.getByText(/应用失败，已恢复/).isVisible());
            assert.deepEqual(errors,[]);
            await page.close();
        }
        console.log('PASS LuCI desktop/mobile, 7 controls, draft, undo, save, reload, error, rollback, resume and permission states');
    }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1});
