'use strict';
'require view';
'require uci';
'require request';
'require ui';

const config = 'passwall2';
const anchors = {
    before_world: 'WorldFirst', before_directfront: 'DirectFront',
    before_proxyfront: 'ProxyFront', before_cn: 'CN'
};

function earlier(a, b) {
    return a.rank < b.rank || (a.rank === b.rank && a.id < b.id);
}

// These lists define display order only. Each entry retains its own routing ID.
const families = [
    ['Google', 'Google', 'Google GoogleGmail GoogleDrive GoogleMaps GoogleScholar GoogleGemini Youtube YoutubeMusic Android GooglePlay Googlefcm GooglefcmIntl Gstatic GoogleTrustServices GoogleRegistry GoogleRegistryTld'],
    ['Microsoft', 'Microsoft · 微软', 'Microsoft Microsoft365 Onedrive Bing Linkedin Github GithubCopilot GithubTelemetry Azure MicrosoftDev MicrosoftPki Xbox ActivisionBlizzard Activision Blizzard'],
    ['Steam', 'Steam · Valve', 'Steam SteamStore SteamCommunity SteamDownloadCn SteamDownloadWorld'],
    ['Apple', 'Apple · 苹果', 'Apple Icloud Icloudprivaterelay AppleMusic ApplePodcasts AppleTvplus AppleIntelligence AppleDev AppleUpdate'],
    ['Meta', 'Meta', 'Meta Facebook FacebookDev Messenger Instagram Threads Whatsapp Oculus'],
    ['Tencent', '腾讯 · Tencent', 'TencentIntl Wetv TencentGamesIntl Riot QcloudIntl'],
    ['Amazon', 'Amazon · 亚马逊', 'Amazon Primevideo Twitch Aws Amazontrust'],
    ['ByteDance', '字节跳动 · ByteDance', 'BytedanceIntl Tiktok Capcut LarkGlobal BytedanceAiCn'],
    ['Alibaba', '阿里巴巴 · Alibaba', 'AlibabaIntl YoukuIntl AlibabacloudIntl AliyunIntl'],
    ['Bilibili', '哔哩哔哩 · Bilibili', 'BilibiliIntl BilibiliCdnIntl'],
    ['Disney', 'Disney · 迪士尼', 'Disney Hulu'],
    ['Huawei', '华为 · Huawei', 'HuaweiIntl HuaweicloudIntl'],
    ['Mozilla', 'Mozilla', 'Mozilla Firefox'],
    ['Adobe', 'Adobe', 'Adobe AdobeActivation'],
    ['Sony', 'Sony · 索尼', 'Sony Playstation Sonypictures'],
    ['Atlassian', 'Atlassian', 'Atlassian Trello'],
    ['Jetbrains', 'JetBrains', 'Jetbrains JetbrainsAi']
];
const familyById = new Map();
for (const [key, label, members] of families)
    for (const name of members.split(' ')) familyById.set('Pf' + name, {key, label});

return view.extend({
    load() {
        return Promise.all([
            uci.load(config),
            request.get(L.resource('pw2-platform/catalog-v1.json'), { cache: false }).then(r => {
                if (!r.ok) throw new Error('读取平台目录失败');
                return r.json();
            })
        ]);
    },

    render(data) {
        const entries = data[1].slice();
        const steam = entries.find(i => i.id === 'PfSteam');
        if (steam) {
            for (const [id,label,host] of [
                ['PfSteamStore','Steam 全球商店','store.steampowered.com'],
                ['PfSteamCommunity','Steam 社区','steamcommunity.com']
            ]) {
                if (!entries.some(i=>i.id===id))
                    entries.push({id,label,domains:['domain:'+host],ips:[],aliases:[],
                        position:steam.position,rank:steam.rank-1,outbound:'inherit'});
            }
        }
        const shunt = uci.get_first(config, 'global', 'node');
        const owner = uci.get(config, shunt);
        if (!owner || owner.protocol !== '_shunt' || owner.shunt_group !== 'CN')
            return E('p', {}, '请在 PassWall2 基本设置中选用校园 CN 分流节点，再打开此页。');

        const byId = new Map(entries.map(item => [item.id, item]));
        const editable = L.hasViewPermission();
        const get = id => uci.get(config, shunt, id) || '';
        const edits = new Map();
        const nodes = uci.sections(config, 'nodes');
        const nodeLabel = id => {
            const node = nodes.find(row => row['.name'] === id);
            return node ? (node.remarks || id) : id;
        };
        const defaultId = get('default_node');
        const choices = [
            ['', '关闭此项 · 继续匹配后续规则'],
            ['_default', '默认节点' + (defaultId ? ' · ' + nodeLabel(defaultId) : '')],
            ['_direct', '直连'], ['_blackhole', '拦截']
        ];
        for (const node of nodes) {
            if (node['.name'] !== shunt && node.address && !String(node.protocol || '').startsWith('_'))
                choices.push([node['.name'], (node.remarks || node['.name']) + (node.protocol ? ' · ' + node.protocol : '')]);
        }
        const knownChoices = new Set(choices.map(pair => pair[0]));
        const originalValue = new Map(entries.map(item => [item.id, get(item.id)]));
        const familiesInOrder = families.map(([key, label, members]) => ({
            key, label, rows: members.split(' ').map(name => byId.get('Pf' + name)).filter(Boolean)
        })).filter(group => group.rows.length);
        const collator = new Intl.Collator('zh-CN', {numeric: true});
        const other = entries.filter(item => !familyById.has(item.id)).sort((a, b) =>
            collator.compare(a.label, b.label) || a.id.localeCompare(b.id));
        const searchable = new Map(entries.map(item => [item.id, [
            item.label, item.id.slice(2), ...(item.aliases || []), ...(item.domains || []), ...(item.ips || [])
        ].join(' ').toLowerCase()]));
        const query = E('input', {type: 'search', class: 'cbi-input-text pfc-search',
            'aria-label': '搜索服务', placeholder: '搜索平台或服务'});
        const list = E('div', {class: 'pfc-list'});
        const matches = E('span', {class: 'pfc-muted', role: 'status'});
        const feedback = E('div', {class: 'pfc-message', role: 'alert'});
        const changed = E('span', {class: 'pfc-muted', 'aria-live': 'polite'});
        const reset = E('button', {type: 'button', class: 'cbi-button pfc-reset'}, '撤销本页更改');
        const save = E('button', {type: 'button', class: 'cbi-button cbi-button-apply pfc-save'}, '保存并应用');
        const pageSize = 24;
        const openFamilies = new Set([familiesInOrder[0]?.key]);
        let page = 0;
        let busy = false;
        let staged = false;

        function updateActions() {
            const count = edits.size;
            changed.textContent = count ? '已修改 ' + count + ' 项' : '';
            reset.hidden = !count || staged;
            reset.disabled = busy;
            save.disabled = !editable || !count || busy || staged;
        }

        function makeRow(item) {
            const selected = edits.has(item.id) ? edits.get(item.id) : originalValue.get(item.id);
            const select = E('select', {class: 'cbi-input-select pfc-select',
                'data-rule-id': item.id, 'aria-label': item.label + ' 出站'});
            for (const [value, label] of choices) select.add(new Option(label, value));
            if (!knownChoices.has(selected))
                select.add(new Option('现有出站 · ' + nodeLabel(selected), selected));
            select.value = selected;
            select.disabled = !editable || busy || staged;
            const title = E('label', {for: 'pfc-' + item.id, class: 'pfc-name'}, [item.label]);
            select.id = 'pfc-' + item.id;
            const row = E('div', {class: 'pfc-row'}, [title, select]);
            row.classList.toggle('pfc-edited', edits.has(item.id));
            select.addEventListener('change', () => {
                if (busy || staged || !editable) return;
                if (select.value === originalValue.get(item.id)) edits.delete(item.id);
                else edits.set(item.id, select.value);
                row.classList.toggle('pfc-edited', edits.has(item.id));
                feedback.textContent = '';
                updateActions();
            });
            return row;
        }

        function renderList() {
            const term = query.value.trim().toLowerCase();
            const children = [];
            let total = 0;
            for (const group of familiesInOrder) {
                const allMatch = !term || (group.key + ' ' + group.label).toLowerCase().includes(term);
                const rows = allMatch ? group.rows : group.rows.filter(row => searchable.get(row.id).includes(term));
                if (!rows.length) continue;
                total += rows.length;
                const body = E('div', {class: 'pfc-rows'});
                const details = E('details', {class: 'pfc-group', 'data-family': group.key}, [
                    E('summary', {}, [E('span', {}, group.label), E('small', {}, String(rows.length) + ' 项')]), body
                ]);
                let filled = false;
                function fill() {
                    if (!filled && details.open) {
                        body.replaceChildren(...rows.map(makeRow));
                        filled = true;
                    }
                }
                details.open = Boolean(term) || openFamilies.has(group.key);
                fill();
                details.addEventListener('toggle', () => {
                    if (!term) {
                        if (details.open) openFamilies.add(group.key);
                        else openFamilies.delete(group.key);
                    }
                    fill();
                });
                children.push(details);
            }
            const remaining = term ? other.filter(item => searchable.get(item.id).includes(term)) : other;
            total += remaining.length;
            if (remaining.length) {
                const pages = Math.ceil(remaining.length / pageSize);
                page = Math.max(0, Math.min(page, pages - 1));
                const from = page * pageSize;
                const header = E('div', {class: 'pfc-other-head'}, [
                    E('strong', {}, '其他服务'), E('small', {}, remaining.length + ' 项')
                ]);
                const rows = E('div', {class: 'pfc-rows'}, remaining.slice(from, from + pageSize).map(makeRow));
                const section = E('section', {class: 'pfc-group'}, [header, rows]);
                if (pages > 1) {
                    const previous = E('button', {type: 'button', class: 'cbi-button'}, '上一页');
                    const next = E('button', {type: 'button', class: 'cbi-button'}, '下一页');
                    const indicator = E('span', {class: 'pfc-muted'}, (page + 1) + ' / ' + pages);
                    const updatePage = offset => {
                        page += offset;
                        renderList();
                        const head = list.querySelector('.pfc-other-head');
                        if (head) { head.tabIndex = -1; head.focus({preventScroll: true}); head.scrollIntoView({block: 'start'}); }
                    };
                    previous.disabled = page === 0;
                    next.disabled = page + 1 === pages;
                    previous.addEventListener('click', () => updatePage(-1));
                    next.addEventListener('click', () => updatePage(1));
                    section.appendChild(E('nav', {class: 'pfc-pages', 'aria-label': '其他服务分页'}, [previous, indicator, next]));
                }
                children.push(section);
            }
            if (!total) children.push(E('p', {class: 'pfc-empty'}, '没有找到匹配的服务。'));
            list.replaceChildren(...children);
            matches.textContent = (term ? '找到 ' : '共 ') + total + ' 项服务';
            updateActions();
        }

        function prepare(item, value) {
            const existing = uci.get(config, item.id);
            if (existing && (existing['.type'] !== 'shunt_rules' || existing.group !== owner.shunt_group ||
                existing.remarks !== item.label)) throw new Error('规则名称冲突，请检查「' + item.label + '」。');
            if (!existing && value) {
                const anchor = anchors[item.position];
                const rules = uci.sections(config, 'shunt_rules');
                if (rules.some(n => n.remarks === item.label && n['.name'] !== item.id))
                    throw new Error('其他规则已使用名称「' + item.label + '」。');
                if (!rules.some(n => n['.name'] === anchor && n.group === owner.shunt_group))
                    throw new Error('「' + item.label + '」的优先级参照规则已变化，请检查分流规则组。');
                return {item, value, anchor};
            }
            return {item, value};
        }

        function assign({item, value, anchor}) {
            if (anchor) {
                const rules = uci.sections(config, 'shunt_rules');
                const base = rules.find(n => n['.name'] === anchor);
                const next = rules.find(n => {
                    const other = byId.get(n['.name']);
                    return n['.index'] < base['.index'] && n.group === owner.shunt_group && other &&
                        other.position === item.position && earlier(item, other);
                });
                uci.add(config, 'shunt_rules', item.id);
                uci.set(config, item.id, 'remarks', item.label);
                uci.set(config, item.id, 'group', owner.shunt_group);
                if (item.domains.length) uci.set(config, item.id, 'domain_list', item.domains.join('\n'));
                if (item.ips.length) uci.set(config, item.id, 'ip_list', item.ips.join('\n'));
                uci.move(config, item.id, next ? next['.name'] : anchor, false);
            }
            if (value) uci.set(config, shunt, item.id, value);
            else uci.unset(config, shunt, item.id);
        }

        function signature(sections) {
            return JSON.stringify(sections.map(row => [
                row['.name'], row['.type'],
                Object.keys(row).filter(k => !k.startsWith('.')).sort().map(k => [k, row[k]])
            ]));
        }
        function localSignature() {
            // sections() includes options queued for deletion; get() resolves their live value.
            return signature(uci.sections(config).map(row => {
                const result = Object.assign({}, row);
                for (const key of Object.keys(row)) {
                    if (!key.startsWith('.') && uci.get(config, row['.name'], key) == null) delete result[key];
                }
                return result;
            }));
        }
        const initial = localSignature();
        async function remoteSignature() {
            const remote = await uci.callLoad(config);
            const rows = Object.entries(remote).map(([name, row]) => Object.assign({'.name': name}, row));
            return signature(rows.sort((a, b) => a['.index'] - b['.index']));
        }
        function pendingPackages(delta) {
            return Object.keys(delta).filter(key => Array.isArray(delta[key]) && delta[key].length);
        }
        async function saveStage() {
            const expected = localSignature();
            await uci.save();
            const packages = pendingPackages(await uci.changes());
            if (packages.some(key => key !== config) || await remoteSignature() !== expected)
                throw new Error('暂存后检测到其他编辑。');
        }
        async function applyEdits() {
            if (busy || staged || !editable || !edits.size) return;
            busy = true;
            updateActions();
            feedback.textContent = '';
            try {
                if (pendingPackages(await uci.changes()).length)
                    throw new Error('LuCI 有其他未应用的更改。请先处理，再重新打开目录。');
                if (await remoteSignature() !== initial)
                    throw new Error('PassWall2 配置已变化。请重新打开目录，核对后再保存。');
                const plans = Array.from(edits, ([id, value]) => prepare(byId.get(id), value));
                const labels = new Set();
                for (const {item, anchor} of plans) {
                    if (anchor && labels.has(item.label)) throw new Error('新增服务规则重名，请检查「' + item.label + '」。');
                    if (anchor) labels.add(item.label);
                }
                staged = true;
                uci.set_first(config, 'global', 'flush_set', '1');
                // This firmware skips reordering when the same UCI save also deletes an option.
                // Stage new rules first in that case. Both stages share one checked Apply.
                const split = plans.some(plan => plan.anchor) && plans.some(plan => !plan.value);
                for (const plan of plans) if (!split || plan.value) assign(plan);
                await saveStage();
                if (split) {
                    for (const plan of plans) if (!plan.value) assign(plan);
                    await saveStage();
                }
                await ui.changes.init();
                feedback.textContent = '已暂存，正在应用 ' + plans.length + ' 项更改。';
                ui.changes.apply(true);
            } catch (error) {
                feedback.textContent = (error.message || String(error)) +
                    (staged ? ' 请查看 LuCI 未应用的更改，核对后重新打开本页。' : '');
            } finally {
                busy = false;
                updateActions();
                if (staged) for (const select of list.querySelectorAll('select')) select.disabled = true;
            }
        }

        query.addEventListener('input', () => { page = 0; renderList(); });
        reset.addEventListener('click', () => {
            if (staged || busy) return;
            edits.clear();
            feedback.textContent = '';
            renderList();
        });
        save.addEventListener('click', applyEdits);
        renderList();
        const style = [
            '.pfc{max-width:72rem;margin:1rem auto 2rem;font:inherit;color:inherit}',
            '.pfc *{box-sizing:border-box}.pfc [hidden]{display:none!important}',
            '.pfc-tools,.pfc-actions,.pfc-pages,.pfc-other-head{display:flex;align-items:center;gap:.65rem;flex-wrap:wrap}',
            '.pfc-tools{justify-content:space-between;margin-bottom:.8rem}.pfc-tools .pfc-search{width:min(27rem,100%);max-width:100%;min-height:2.5rem}',
            '.pfc-list{display:grid;gap:.55rem}.pfc-group{border:1px solid rgba(128,139,159,.35);border-radius:.55rem;overflow:hidden}',
            '.pfc-group>summary,.pfc-other-head{padding:.8rem 1rem;background-color:rgba(120,132,155,.07);font-weight:600;min-height:2.85rem}',
            '.pfc-group>summary{display:list-item;cursor:pointer}.pfc-group>summary:focus-visible{outline:2px solid currentColor;outline-offset:-3px}',
            '.pfc-group small{font-weight:normal;opacity:.75;margin-inline-start:.6rem}.pfc-row{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);align-items:center;gap:1rem;padding:.5rem 1rem;border-top:1px solid rgba(128,139,159,.19)}',
            '.pfc-name{font-weight:500;overflow-wrap:anywhere;margin:0}.pfc-row .pfc-select{width:100%;max-width:100%;min-width:0;min-height:2.25rem}',
            '.pfc-row.pfc-edited{box-shadow:inset 3px 0 #6477df}.pfc-pages{justify-content:center;padding:.7rem}.pfc .cbi-button{width:auto;max-width:100%;min-height:2.2rem;margin:0}',
            '.pfc-actions{justify-content:flex-end;margin:.8rem 0}.pfc-message:not(:empty){margin:.6rem 0}.pfc-empty{padding:1rem}.pfc-muted{font-size:.9em;opacity:.85}',
            '@media(max-width:600px){.pfc{margin:.6rem 0}.pfc-row{grid-template-columns:minmax(0,1fr);gap:.25rem;padding:.6rem .8rem}.pfc-group>summary,.pfc-other-head{padding:.65rem .8rem}.pfc-tools .pfc-search{width:100%}.pfc-actions{justify-content:flex-start}}'
        ].join('\n');
        return E('div', {class: 'cbi-map'}, [E('h2', {}, '平台出站目录'), E('style', {}, style),
            E('div', {class: 'pfc'}, [
                E('div', {class: 'pfc-tools'}, [query, matches]),
                E('div', {class: 'pfc-actions'}, [changed, reset, save]),
                feedback, list,
                E('p', {}, E('a', {href: L.url('admin/services/passwall2/settings')}, 'PassWall2 基本设置'))
            ])
        ]);
    },
    handleSaveApply: null, handleSave: null, handleReset: null
});
