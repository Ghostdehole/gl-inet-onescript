'use strict';
'require view';
'require rpc';
'require ui';

const getState = rpc.declare({ object: 'mt3600be.routing', method: 'status' });
const submit = rpc.declare({
    object: 'mt3600be.routing', method: 'submit', params: ['operation', 'revision', 'bits', 'mode']
});
const flags = ['block_foreign_quic','reject_foreign_stun','firefox_canary','extra_ads',
               'triple_dns','startup_guard','balanced_filter','phishing_active'];
const encrypted = [
    ['encrypted_dns_cn','国内公共加密 DNS','阿里 DNS、腾讯 DNSPod 等已收录的域名和 IP。',['direct','proxy','reject']],
    ['encrypted_dns_world','海外公共加密 DNS','Google、Cloudflare、Quad9、AdGuard 等已收录的域名和 IP。',['proxy','reject']],
    ['encrypted_dns_853','未知 DoT / DoQ','前两组及优先保护规则未命中的 TCP、UDP 853 端口。',['proxy','reject']]
];
const labels = {direct:'直连',proxy:'代理',reject:'拦截'};
const codes = {proxy:'0',reject:'1',direct:'2'};
const keys = flags.concat(encrypted.map(([key])=>key));
function encode(options) {
    let bits = '';
    for (const key of flags) {
        if (typeof options[key] !== 'boolean') return null;
        bits += options[key] ? '1' : '0';
    }
    for (const [key,,,choices] of encrypted) {
        if (!choices.includes(options[key])) return null;
        bits += codes[options[key]];
    }
    return bits;
}
function validState(state) {
    return state && !state.error && state.options && state.defaults && encode(state.options) && encode(state.defaults) &&
        typeof state.revision === 'string' && /^[a-f0-9]{24}$/.test(state.revision) &&
        ['tproxy','redirect'].includes(state.mode) &&
        (state.applyPending === undefined || typeof state.applyPending === 'boolean') &&
        (state.job == null || (typeof state.job.id === 'string' && /^[a-f0-9]{16}$/.test(state.job.id) &&
            Object.prototype.hasOwnProperty.call(verbs,state.job.op) && typeof state.job.code === 'string')) &&
        ['active','attached','selected','pending','intact','recoveryPending','corePending'].every(key=>typeof state[key]==='boolean');
}
const policies = [
    ['block_foreign_quic', '阻断海外 QUIC', '仅拦截命中海外代理规则的 UDP 443，促使支持回退的应用改用 TCP。国内直连和微信保持原样。'],
    ['reject_foreign_stun', '阻断海外 STUN / TURN', '关闭时走代理。开启后部分海外音视频、游戏语音可能无法连接。'],
    ['extra_ads', '国内应用广告增强', '由 sing-box 拦截更多广告。若出现页面或小程序异常，可在此关闭。'],
    ['triple_dns', '三路远程 DNS 回退', '按顺序使用 Cloudflare、Google、Quad9。关闭后只用 Cloudflare，失败仍不会转交国内 DNS。'],
    ['firefox_canary', 'Firefox DoH 金丝雀', '向 Firefox 返回网络已设置 DNS 的信号。浏览器显式指定的 DoH 仍需单独管理。'],
    ['startup_guard', '启动与故障保护', '主局域网 br-lan 的 IPv4 保护。代理不可用时阻止公网 TCP、UDP 及未接管的普通 DNS，直至服务恢复。'],
    ['balanced_filter', 'PRO + TIF Mini + 秋风', '仅由 sing-box 拦截，保留微信直连。首次启用下载匹配当前规则的组合包和备用包。TIF 过期后，下次加载只用 PRO 和秋风。'],
    ['phishing_active', '活跃仿冒网站防护', '按完整主机名拦截近期仿冒网站，保留微信和已核实的例外。独立于广告过滤，过期后下次加载暂停使用。']
];
const reasons = {
    unavailable: '暂时无法联系后台，请刷新核对结果。',
    invalid: '无法读取增强设置，请检查安装状态。', pending: 'PassWall2 有未应用的改动，请先完成或撤销这些改动。',
    profile: '请先在 PassWall2 选择 sing-box 的 CN 分流配置，并启用客户端代理。',
    stale: '其他页面已更改配置，请刷新后再试。', busy: '另一个操作正在进行，请稍后刷新。',
    schedule: '规则已通过验证，但未能启用自动更新，请检查 cron。',
    inactive: '增强策略尚未通过运行检查，请检查规则、引擎和服务。', no_previous: '没有可用的上一版规则。',
    paused: '当前已暂停自动更新。', failed: '操作未通过校验。请刷新查看当前运行状态。',
    priority: '新规则与本机的分流优先级冲突，已保留当前规则。请在 PassWall2 的规则管理中核对手动排序。',
    download: '未能取得完整、匹配的规则，已保留原版。', restored: '应用失败，已恢复上一份配置并核验服务。',
    recovery: '未能确认规则及服务已恢复，请立即检查 PassWall2。',
    corePending: '核心升级尚未确认。请等待升级结束，若仍异常，请先核查核心与启动日志。',
    applyPending: '分流设置正在应用或恢复中，请稍候并刷新。若长时间未完成，请在局域网内核对 PassWall2 和待恢复的设置，再用实际目录名替换 XXXXXXXX 后运行 sh /usr/libexec/routing-rules/engine/control.sh recover /tmp/mt3600be-routing/apply.XXXXXXXX。',
    recoveryPending: '上次规则切换仍待确认。若切换正在进行，请稍候并刷新。若长时间未完成，请检查 PassWall2 后执行 sh /usr/libexec/routing-rules/update-release.sh recover。',
    guard: '临时防护未确认解除，请立即检查局域网转发和 DNS。',
    interrupted: '任务被中断，请刷新核对实际配置。'
};
const verbs = {apply:'保存并应用', check:'检查更新', install:'安装规则', update:'更新并应用', rollback:'回退规则', resume:'恢复更新'};
function recoveryMessage(state) {
    if (state.corePending) return reasons.corePending;
    if (state.applyPending) return state.job && state.job.code === 'running'
        ? '分流设置正在应用或恢复中，请等待后台任务完成。' : reasons.applyPending;
    return state.recoveryPending ? reasons.recoveryPending : '';
}
const css = `
#mt-route{--bg:#fff;--ink:#1d2940;--muted:#617088;--line:#e0e5ed;--blue:#3956d5;--fill:#3956d5;--tint:#eff3ff;--good:#097555;--goodbg:#e7f7ef;--bad:#9c4910;--badbg:#fff2dc;color:var(--ink);font-size:14px;line-height:1.55;max-width:1120px;margin:0 auto;padding:0 0 18px;width:100%;text-align:left}
#mt-route *{box-sizing:border-box}
#mt-route .rr-flex,#mt-route .rr-row,#mt-route .rr-top,#mt-route .rr-buttons{display:flex;align-items:center;gap:10px}
#mt-route .rr-flex,#mt-route .rr-top,#mt-route .rr-buttons{flex-wrap:wrap}
#mt-route .rr-top,#mt-route .rr-row{justify-content:space-between}
#mt-route .rr-top{margin:0 0 14px;padding:14px 20px;border-radius:13px;background:var(--bg);box-shadow:0 2px 7px #16284c0d}
#mt-route .rr-title{font-size:25px;line-height:1.35;font-weight:700;letter-spacing:.01em}
#mt-route .rr-box,#mt-route .rr-bar{background:var(--bg);border:1px solid var(--line);border-radius:13px;box-shadow:0 2px 5px #16284c04;min-width:0;padding:18px 22px}
#mt-route .rr-grid{display:grid;grid-template-columns:1fr 1fr;gap:15px;margin:15px 0}
#mt-route .rr-head{font-size:17px;font-weight:650;line-height:1.6;margin-bottom:6px}
#mt-route .rr-sub{font-size:13px;color:var(--muted);overflow-wrap:anywhere;font-weight:400}
#mt-route .rr-metrics{display:grid;grid-template-columns:repeat(4,1fr);margin:15px 0}
#mt-route .rr-metrics>div{border-left:1px solid var(--line);padding:0 18px}
#mt-route .rr-metrics>div:first-child{padding-left:0;border:0}
#mt-route .rr-value{color:var(--ink);font-size:22px;font-weight:650;font-variant-numeric:tabular-nums}
#mt-route .rr-policy{display:flex;align-items:center;justify-content:space-between;gap:16px;padding:16px 0;border-bottom:1px solid var(--line)}
#mt-route .rr-policy:last-child{padding-bottom:1px;border:0}
#mt-route .rr-label{font-size:15px;font-weight:600;margin-bottom:4px}
#mt-route .rr-policy.rr-changed .rr-label:after{content:'待应用';background:var(--tint);color:var(--blue);font-size:11px;padding:2px 5px;margin-left:8px;border-radius:5px}
#mt-route button{font-family:inherit;min-width:0;min-height:36px;cursor:pointer;margin:0;box-shadow:none;letter-spacing:normal;line-height:1.4;text-transform:none;position:relative;flex:none;color:var(--ink);background:var(--bg);border:1px solid var(--line);border-radius:8px;font-size:13px;padding:7px 14px;white-space:normal}
#mt-route button:disabled{cursor:default;opacity:.5}
#mt-route button:focus-visible{outline:3px solid #92b4fc;outline-offset:3px}
#mt-route button:hover:not(:disabled){border-color:var(--blue)}
#mt-route button.rr-primary{background:var(--fill);color:white;border-color:transparent;font-weight:600}
#mt-route button.rr-toggle{width:44px;height:25px;min-height:25px;background:#9faabd;padding:0;border:0;border-radius:16px;align-self:center}
#mt-route .rr-toggle:before{content:'';position:absolute;left:3px;top:3px;width:19px;height:19px;background:white;box-shadow:0 1px 3px #1920383d;border-radius:50%;transition:transform .15s}
#mt-route .rr-toggle[aria-checked=true]{background:var(--fill)}
#mt-route .rr-toggle[aria-checked=true]:before{transform:translateX(19px)}
#mt-route .rr-segment{display:inline-flex;gap:2px;background:var(--tint);border-radius:10px;padding:4px;margin-top:8px}
#mt-route .rr-segment button{font-size:13px;min-height:30px;font-weight:600;padding:5px 12px;background:none;color:var(--muted);border:1px solid transparent}
#mt-route .rr-segment [aria-pressed=true]{background:var(--bg);border-color:var(--line);color:var(--blue)}
#mt-route .rr-chip{border-radius:20px;background:var(--goodbg);color:var(--good);font-size:12px;padding:4px 10px;display:inline-flex;align-items:center;gap:6px;font-weight:600}
#mt-route .rr-chip:before{content:'';width:7px;height:7px;border-radius:50%;background:currentColor}
#mt-route .rr-chips{display:flex;flex-wrap:wrap;gap:7px}
#mt-route .rr-note{padding:11px 15px;border-radius:9px;margin:12px 0;background:var(--tint);color:var(--blue);font-size:14px;overflow-wrap:anywhere}
#mt-route .rr-warn{background:var(--badbg);color:var(--bad)}
#mt-route .rr-ok{background:var(--goodbg);color:var(--good)}
#mt-route .rr-bar.rr-dirty{position:sticky}#mt-route .rr-bar{bottom:10px;z-index:12;padding:14px 18px;margin-top:15px;box-shadow:0 3px 18px #16284c14;flex-wrap:wrap}
#mt-route .rr-space{margin-top:12px}
#mt-route .rr-dns{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));margin:14px 0 6px}
#mt-route .rr-dns>div{padding:0 18px;min-width:0;border-left:1px solid var(--line);display:flex;flex-direction:column;align-items:flex-start}
#mt-route .rr-dns>div:first-child{padding-left:0;border:0}
#mt-route .rr-dns>div:last-child{padding-right:0}
#mt-route .rr-dns .rr-sub{flex:1}
#mt-route .rr-dns .rr-segment{display:flex;width:100%;gap:4px;margin-top:12px}
#mt-route .rr-dns button{flex:1;min-width:0;padding:6px 3px;min-height:34px}
#mt-route .rr-dns [aria-pressed=true]{background:var(--fill);color:#fff;border-color:transparent}
#mt-route .rr-dns-note{margin-bottom:0}
@media(max-width:1040px){#mt-route .rr-dns{grid-template-columns:1fr}#mt-route .rr-dns>div{padding:15px 0;border-left:0;border-top:1px solid var(--line)}#mt-route .rr-dns>div:last-child{padding-bottom:2px}#mt-route .rr-dns .rr-segment{max-width:390px}}
#mt-route [hidden]{display:none!important}
#mt-route a{font-size:13px;color:var(--blue);text-decoration:none;margin-right:14px}
#mt-route .rr-wrap{overflow-wrap:anywhere;min-width:0}
#mt-route .rr-code{font-family:ui-monospace,monospace;font-size:13px;overflow-wrap:anywhere}
@media(max-width:1040px){#mt-route .rr-grid{grid-template-columns:1fr}#mt-route .rr-box{padding:16px}}
@media(max-width:660px){#mt-route .rr-top{padding:12px;gap:6px}#mt-route .rr-metrics{grid-template-columns:1fr 1fr;row-gap:12px}#mt-route .rr-metrics>div:nth-child(3){padding-left:0;border:0}#mt-route .rr-value{font-size:19px}#mt-route .rr-policy{gap:12px}#mt-route .rr-bar{bottom:4px;padding:10px}#mt-route .rr-buttons{gap:5px}#mt-route button{padding:8px 10px}#mt-route .rr-toggle:after{content:'';position:absolute;inset:-9px 0}#mt-route .rr-bar .rr-buttons{flex-grow:1;justify-content:flex-end}#mt-route .rr-title{font-size:22px}}
@media(prefers-reduced-motion:reduce){#mt-route .rr-toggle:before{transition:none}}
body.dark #mt-route,html[data-darkmode="true"] #mt-route,html[data-theme="dark"] #mt-route,html[data-argon-mode="dark"] #mt-route{--bg:#252b37;--ink:#edf1fb;--muted:#b5c0d3;--line:#424c61;--blue:#afbeff;--fill:#4a61cd;--tint:#2e3856;--good:#82e3bc;--goodbg:#1d4439;--bad:#ffca89;--badbg:#503921}
@media(prefers-color-scheme:dark){html:not([data-argon-mode="light"]):not([data-theme="light"]) #mt-route{--bg:#252b37;--ink:#edf1fb;--muted:#b5c0d3;--line:#424c61;--blue:#afbeff;--fill:#4a61cd;--tint:#2e3856;--good:#82e3bc;--goodbg:#1d4439;--bad:#ffca89;--badbg:#503921}}
`;

function el(tag, cls, ...children) {
    const node = document.createElement(tag);
    if (cls) node.className = cls;
    for (const child of children) if (child != null) node.append(child);
    return node;
}
const box = (cls, ...children) => el('div', cls, ...children);
const sub = (...children) => box('rr-sub', ...children);
const head = title => box('rr-head', title);
function button(name, fn, cls) {
    const b = el('button', cls, name);
    b.type = 'button';
    b.addEventListener('click', fn);
    return b;
}
function confirmDialog(title, text, go) {
    ui.showModal(title, [
        el('p', '', text),
        box('right', button('取消', () => ui.hideModal(), 'btn'),
            button('确认', () => { ui.hideModal(); go(); }, 'btn cbi-button-action important'))
    ]);
}
function statusMessage(job, state) {
    if (!job) return '';
    if (job.code === 'running') return verbs[job.op] + '中，请稍候。可以离开页面，任务会在后台继续。';
    if (job.code === 'current') return '已校验，当前已是最新规则。';
    if (job.code !== 'success') return reasons[job.code] || reasons.failed;
    if (job.op === 'check') return '已校验 ' + (job.target || '') + '，尚未切换。';
    if (job.op === 'rollback') return '已回退到上一版规则，自动更新已暂停。';
    return state.active ? verbs[job.op] + '完成，运行配置已核验。' : '操作已完成，请核对当前服务状态。';
}
function stamp(ts) { return ts ? new Date(ts * 1000).toLocaleString('zh-CN', {hour12:false}) : ''; }

return view.extend({
    handleSaveApply: null,
    handleSave: null,
    handleReset: null,
    load() { return getState().catch(() => ({error:'unavailable'})); },
    render(initial) {
        const root = box('');
        root.id = 'mt-route';
        let state, draft, mode, busy = false, refreshing = false, ticket, timer, failures = 0, unconfirmed;
        const writable = typeof L.hasViewPermission !== 'function' || !!L.hasViewPermission();
        function report(message, warn) {
            const note = root.querySelector('[data-alert]');
            note.hidden = !message;
            note.className = 'rr-note' + (warn ? ' rr-warn' : '');
            note.textContent = message || '';
        }
        function later() {
            clearTimeout(timer);
            timer = setTimeout(() => { if (root.isConnected) refresh(true); }, 2600);
        }
        function lockButtons() {
            const buttons = root.querySelectorAll('button:enabled');
            for (const btn of buttons) btn.disabled = true;
            return buttons;
        }
        async function refresh(poll) {
            if (refreshing) return;
            refreshing = true;
            clearTimeout(timer);
            lockButtons();
            try {
                const next = await getState();
                if (!validState(next)) throw new Error();
                failures = 0;
                if (unconfirmed) {
                    // A lost submit reply may leave only the preceding job on the server.
                    const sameJob = !next.job || (state.job && next.job.id === state.job.id);
                    const keep = unconfirmed === 'apply' && sameJob && next.revision === state.revision &&
                        next.active && next.intact && next.attached && next.selected && !next.pending &&
                        !recoveryMessage(next);
                    unconfirmed = null;
                    draw(next, keep);
                    if (keep) report('提交结果未确认，已保留本页改动。请先核对当前配置，再决定是否重新提交。', true);
                    else if (sameJob && !recoveryMessage(next))
                        report('提交结果未确认，请核对实际配置。', true);
                    return;
                }
                if (ticket && (!next.job || next.job.id !== ticket)) {
                    ticket = null;
                    draw(next);
                    if (!recoveryMessage(next))
                        report(next.job ? '另一项操作已开始，当前显示最新状态。' : '未找到本次任务记录，请核对实际配置。', true);
                    return;
                }
                draw(next);
            } catch (e) {
                if ((poll || busy) && ++failures < 20) { later(); return; }
                busy = false;
                const badge = root.querySelector('.rr-top .rr-chip');
                badge.classList.add('rr-warn');
                badge.textContent = '状态未知';
                const previous = root.querySelector('.rr-box .rr-head');
                if (previous) previous.textContent = '上次读取';
                report(reasons.unavailable, true);
                root.querySelector('[data-refresh]').disabled = false;
            } finally { refreshing = false; }
        }
        function draw(next, keepDraft) {
            clearTimeout(timer);
            state = next || {};
            const valid = validState(state);
            const pendingCheck = recoveryMessage(state);
            if (pendingCheck || !state.intact || !state.attached || !state.selected)
                state = Object.assign({}, state, {active:false});
            root.replaceChildren(el('style', '', css));
            const alert = box('rr-note');
            alert.dataset.alert = '';
            alert.setAttribute('role', 'status');
            alert.hidden = true;
            const reload = button('刷新状态', () => {
                if (changed()) confirmDialog('重新读取', '将放弃本页尚未应用的改动。', () => refresh(false));
                else refresh(false);
            });
            reload.dataset.refresh = '';
            root.append(box('rr-top', box('rr-flex', box('rr-title','分流增强'),
                el('span','rr-chip' + (valid && state.active ? '' : ' rr-warn'),
                    !valid ? '状态未知' : pendingCheck ? '待核验' : state.active ? '运行中' : '未接管')),reload),alert);
            if (!valid) {
                draft = null;
                report(state.error === 'unavailable' ? reasons.unavailable :
                    pendingCheck || '增强设置无效或页面与后台版本不同，请刷新后核对。',true);return;
            }
            if (!keepDraft) {
                draft = Object.assign({},state.options);
                mode = state.mode;
            }
            busy = !!state.job && state.job.code === 'running';
            if (busy) { ticket = state.job.id;later(); } else ticket=null;
            if (pendingCheck) report(pendingCheck,true);
            else if (!writable) report('当前账号只能查看。',true);
            else if (state.pending) report(reasons.pending,true);
            else if (state.intact===false) report('启动器、分流组件或 PassWall2 版本与已验证版本不一致。请检查安装并重新适配，已暂停写入。',true);
            else if (!state.attached) report('PassWall2 的 sing-box 程序路径未接入独立启动器。请重新安装分流增强。',true);
            else if (!state.selected) report(reasons.profile,true);
            else if (!state.installed) report('已安装增强工具。请先确认客户端代理、CN 分流和直连 ADG 配置，再安装规则。');
            else if (!state.active && !busy) report(state.has_bundle ? reasons.inactive : '当前使用旧版核心规则。更新并应用后可切换增强功能。',true);
            if (state.job && !keepDraft && (!pendingCheck || busy)) {
                const good = ['success','current'].includes(state.job.code);
                const notice=box('rr-note'+(busy?'':good?' rr-ok':' rr-warn'),
                    stamp(state.job.stamp)+' · '+statusMessage(state.job,state));
                notice.setAttribute('role','status');root.append(notice);
            }
            function metric(name,value) { return box('',sub(name),box('rr-value',value)); }
            const tcp = state.tcp === 'tproxy' ? 'TProxy' : state.tcp === 'redirect' ? 'REDIRECT' : '—';
            const chips = box('rr-chips');
            if (state.active) for (const label of ['微信直连保护','严格 DNS 分流','UDP · TProxy']) chips.append(el('span','rr-chip',label));
            if (state.guard) chips.append(el('span','rr-chip rr-warn','启动与故障保护已开启'));
            if (state.active && state.native) chips.append(el('span','rr-chip','云端原生 SRS'));
            if (state.attached) chips.append(el('span',state.entryProtected ? 'rr-chip' : 'rr-chip rr-warn',
                state.entryProtected ? '启动入口已锁定' : '启动入口未锁定'));
            if (state.options.balanced_filter) {
                const text = !state.active ? '扩展状态待核验' : state.filters === 'balanced' ? '三合一已生效' :
                    state.filters === 'expired_pending' ? 'TIF 不在有效期，请更新并应用以切换备用包' :
                    state.filters === 'fresh_pending' ? '备用包生效中，更新并应用可恢复 TIF' :
                    state.filters === 'no_tif' ? 'PRO + 秋风 · TIF 已暂停' :
                    state.filters === 'absent' ? '此离线版本没有扩展包，使用基础规则' : '扩展状态待核验';
                chips.append(el('span',state.active && state.filters==='balanced'?'rr-chip':'rr-chip rr-warn',text));
            }
            if (state.options.phishing_active) {
                const active=state.active && state.phishing==='active' && state.phish_count>0;
                const note=!state.active ? '仿冒防护待核验' : active ? '仿冒防护 · '+Number(state.phish_count).toLocaleString('zh-CN')+' 个主机名' :
                    state.phishing==='expired_pending' ? '仿冒名单已过期，旧名单仍在内存中，请更新并应用' :
                    state.phishing==='fresh_pending' ? '仿冒名单待加载，请更新并应用' :
                    state.phishing==='expired' ? '仿冒防护已暂停，等待有效名单' :
                    state.phishing==='absent' ? '当前版本未配套仿冒名单，请更新规则' : '仿冒防护待核验';
                chips.append(el('span',active?'rr-chip':'rr-chip rr-warn',note));
            }
            root.append(box('rr-box',box('rr-row',head('当前生效'),sub('sing-box '+state.core)),
                box('rr-metrics',metric('TCP 转发',tcp),metric('规则集总数',state.total||'—'),
                    metric('路由规则',state.routes||'—'),metric('DNS 规则',state.dns||'—')),chips,
                box('rr-sub rr-space',state.active ?
                    '包含 '+state.assets+' 个原生规则集。路由器接管的普通 DNS 中，已确认的国内直连域名和节点引导查询使用 ADG，海外与未知域名使用代理 DNS。' :
                    '未核验的项目显示为 —。'),
                box('rr-sub rr-space',state.entryProtected && state.attached ?
                    '请用适配版升级 sing-box。PassWall2 的组件更新无法覆盖启动入口，尝试更新仍可能短暂重启服务。' :
                    '请勿在 PassWall2 中更新 sing-box。请用适配版修复分流增强，确认启动入口已锁定。')));
            const allowed = writable && state.intact && state.attached && state.selected && !pendingCheck && !state.pending && !busy;
            const editable = allowed && state.active;
            const controls = [], actions = [];
            function changed() {
                if (!state || !state.options || !draft) return 0;
                return Number(mode!==state.mode)+keys.filter(k=>draft[k]!==state.options[k]).length;
            }
            function policy(index) {
                const [key,label,desc]=policies[index];
                const toggle=button('',()=>{draft[key]=!draft[key];sync();},'rr-toggle');
                toggle.setAttribute('role','switch');toggle.setAttribute('aria-label',label);
                toggle.setAttribute('aria-describedby','rr-'+key);toggle.disabled=!editable;
                const description=sub(desc); description.id='rr-'+key;
                const row=box('rr-policy',box('rr-wrap',box('rr-label',label),description),toggle);
                controls.push(()=>{toggle.setAttribute('aria-checked',String(draft[key]));row.classList.toggle('rr-changed',draft[key]!==state.options[key]);});
                return row;
            }
            const endpoints=box('rr-dns');
            for (const [key,label,desc,choices] of encrypted) {
                const tab=box('rr-segment');
                const hint=sub(desc);hint.id='rr-'+key;
                const row=box('rr-wrap',box('rr-label',label),hint,tab);
                tab.setAttribute('role','group');
                tab.setAttribute('aria-label',label);
                tab.setAttribute('aria-describedby',hint.id);
                for (const option of choices) {
                    const item=button(labels[option],()=>{draft[key]=option;sync();});
                    item.disabled=!editable;tab.append(item);
                    controls.push(()=>item.setAttribute('aria-pressed',String(draft[key]===option)));
                }
                controls.push(()=>row.classList.toggle('rr-changed',draft[key]!==state.options[key]));
                endpoints.append(row);
            }
            const note=box('rr-note rr-dns-note');
            controls.push(()=>{
                const direct=draft.encrypted_dns_cn==='direct';
                note.classList.toggle('rr-warn',direct);
                note.textContent=direct ? '国内直连时，设备的加密查询直接发给对应服务商，路由器无法过滤查询内容。' :
                    '代理使用当前默认代理节点。拦截会拒绝对应连接。未收录的 HTTPS 域名仍按普通分流处理。';
            });
            root.append(box('rr-box rr-space',head('客户端加密 DNS'),
                sub('先匹配已知服务，再处理其余 853 端口。这里不改变路由器自身的 DNS 上游。'),endpoints,note));
            root.append(box('rr-grid',
                box('rr-box',head('应用与连接'),policy(0),policy(1),policy(2),policy(6)),
                box('rr-box',head('DNS 与网站保护'),policy(7),policy(3),policy(4))));
            const selector=box('rr-segment');
            for (const option of ['tproxy','redirect']) {
                const choice=button(option==='tproxy'?'TProxy':'REDIRECT',()=>{mode=option;sync();});
                choice.disabled=!editable;selector.append(choice);
                controls.push(()=>choice.setAttribute('aria-pressed',String(mode===option)));
            }
            root.append(box('rr-box',head('转发与故障保护'),
                box('rr-policy',box('rr-wrap',box('rr-label','TCP 转发方式'),
                    sub('仅切换 TCP。UDP 继续使用 TProxy，IPv6 设置保持不变。'),selector)),policy(5)));
            async function send(op) {
                if (busy || refreshing || !allowed) return;
                busy=true;
                const enabled=lockButtons();
                report(verbs[op]+'中，请稍候。');
                try {
                    const res=await submit(op,state.revision,encode(draft),mode);
                    if (!res.id) {
                        busy=false;reload.disabled=false;
                        if (res.error==='busy') for (const btn of enabled) btn.disabled=false;
                        report(res.error==='recovery' ? '有待确认的操作，请刷新状态并核对恢复提示。' : reasons[res.error]||reasons.failed,true);return;
                    }
                    ticket=res.id;later();
                } catch (e) {
                    unconfirmed=op;
                    report('等待路由器返回执行结果。网络重连后会自动刷新。');
                    later();
                }
            }
            function action(op) {
                const act=button(verbs[op],()=> {
                    if (op==='check') send(op);
                    else confirmDialog(verbs[op],op==='rollback' ?
                        '将离线恢复上一版规则并暂停自动更新，PassWall2 会短暂重载。' :
                        '将下载并校验整套规则。需要切换时，PassWall2 会短暂重载。',()=>send(op));
                });
                actions.push(act);return act;
            }
            const tools=box('rr-buttons rr-space',action('check'),action(!state.installed?'install':state.paused?'resume':'update'));
            if (state.previous) tools.append(action('rollback'));
            const rules=box('rr-box',box('rr-row',head('规则版本'),sub(state.paused?'自动更新已暂停':state.daily?'北京时间 14:00 更新，开机补查，未成功时每小时重试':state.scheduled?'按计划自动更新':'手动更新')),
                box('rr-code',state.installed||'尚未安装'),tools);
            if (state.previous) rules.append(box('rr-sub rr-space','上一版 '+state.previous));
            if (state.lastCheck && !pendingCheck) rules.append(sub('最近一次计划检查 '+stamp(state.lastCheck.stamp)+' · '+
                ({success:'完成',waiting:'正在等待完整发布，稍后重试',deferred:'等待可用配置',blocked:'本版激活失败，等待新版本或手动处理',
                    recovery:reasons.recovery,restored:reasons.restored,guard:reasons.guard,
                    failed:'未完成，请核对当前规则和服务状态',paused:'暂停中'}[state.lastCheck.code]||'请核对状态')));
            const links=box('rr-space');
            for (const [name,path] of [['平台出站目录','admin/services/pw2_platform_catalog'],['PassWall2','admin/services/passwall2']]) {
                const link=el('a','',name+' ↗');link.href=L.url(...path.split('/'));links.append(link);
            }
            rules.append(links);root.append(box('rr-space',rules));
            const count=sub('');
            const undo=button('撤销',()=>{draft=Object.assign({},state.options);mode=state.mode;sync();});
            const reset=button('恢复默认',()=>{draft=Object.assign({},state.defaults);mode=state.mode;sync();});
            reset.title='恢复各项策略的默认值，保留设备的 TCP 模式。保存后生效。';
            const save=button('保存并应用',()=>{
                if (draft.startup_guard && !state.options.startup_guard)
                    confirmDialog('开启启动与故障保护','若代理不可用，主局域网设备将无法通过 IPv4 直连公网。仍可通过局域网管理路由器。',()=>send('apply'));
                else send('apply');
            },'rr-primary');
            root.append(box('rr-bar rr-row',count,box('rr-buttons',reset,undo,save)));
            function sync() {
                for (const refreshControl of controls) refreshControl();
                const n=changed();
                root.querySelector('.rr-bar').classList.toggle('rr-dirty',!!n);
                count.textContent=busy?'正在执行后台任务':n?n+' 项待应用 · 保存会短暂重载 PassWall2':'没有待应用的改动';
                reset.disabled=!editable;undo.disabled=save.disabled=!editable||!n;
                for (const act of actions) act.disabled=!allowed||!!n;
            }
            sync();
        }
        draw(initial);return root;
    }
});
