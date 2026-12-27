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
    ['Google', 'Google · 谷歌', 'Google GoogleGmail GoogleDrive GoogleMaps GoogleScholar GoogleGemini Youtube YoutubeMusic Android GooglePlay Googlefcm GooglefcmIntl GoogleConnectivity Gstatic GoogleTrustServices GoogleRegistry GoogleRegistryTld Alphabet Firebase Flutter'],
    ['Microsoft', 'Microsoft · 微软', 'Microsoft Microsoft365 Onedrive Bing Linkedin MicrosoftCopilot Github Github1s GithubCopilot GithubTelemetry Azure MicrosoftDev MicrosoftPki Msn Xbox Forza Mojang ActivisionBlizzard Activision Blizzard'],
    ['Steam', 'Steam · Valve', 'Steam SteamStore SteamCommunity SteamDownloadCn SteamDownloadWorld'],
    ['Apple', 'Apple · 苹果', 'Apple Icloud Icloudprivaterelay AppleMusic ApplePodcasts AppleTvplus AppleIntelligence AppleDev AppleUpdate Itunes Beats'],
    ['Meta', 'Meta', 'Meta Facebook FacebookDev Messenger Instagram Threads Whatsapp Oculus MetaAi'],
    ['Tencent', '腾讯 · Tencent', 'TencentIntl Wetv TencentGamesIntl Riot QcloudIntl'],
    ['Amazon', 'Amazon · 亚马逊', 'Amazon Primevideo Twitch Aws Amazontrust Kindle Kindle4rss Audible'],
    ['ByteDance', '字节跳动 · ByteDance', 'BytedanceIntl Tiktok Capcut LarkGlobal BytedanceAiCn'],
    ['Alibaba', '阿里巴巴 · Alibaba', 'AlibabaIntl YoukuIntl AlibabacloudIntl AliyunIntl'],
    ['Bilibili', '哔哩哔哩 · Bilibili', 'BilibiliIntl BilibiliCdnIntl Bilibili2'],
    ['Disney', 'Disney · 迪士尼', 'Disney Hulu'],
    ['Huawei', '华为 · Huawei', 'HuaweiIntl HuaweicloudIntl'],
    ['Mozilla', 'Mozilla', 'Mozilla Firefox'],
    ['Adobe', 'Adobe', 'Adobe AdobeActivation'],
    ['Sony', 'Sony · 索尼', 'Sony Playstation Sonypictures'],
    ['Atlassian', 'Atlassian', 'Atlassian Trello'],
    ['Jetbrains', 'JetBrains', 'Jetbrains JetbrainsAi'],
    ['X', 'X · Twitter', 'Twitter Xai'],
    ['Cloudflare', 'Cloudflare', 'Cloudflare CloudflareIpfs']
];
// Navigation only. Never infer a route, add a UCI section or reorder a rule on load.
// A service has one row, even when it also appears in searches for another topic.
const topics = [
    ['AI', 'AI 与智能助手', 'Openai Anthropic Perplexity Huggingface Cursor Groq Cerebras Elevenlabs Windsurf Poe Manus Comfy ComfyUiLauncher Kaggle Neuralink Youmind Dola'],
    ['Chat', '聊天与会议', 'Telegram Nicegram Discord Signal Line Kakao Viber Matrix Slack Zoom Teamspeak Webex Talkatone Clubhouse UuChat Keybase Freenode Chatango Twilio'],
    ['Stream', '影视与直播', 'Netflix Hbo Dazn Abema Amc Hulu Hotstar Discoveryplus Espn Paramountplus Nbcuniversal Showtimeanytime Viu Tubi Vimeo Dailymotion Roku Plex Kodi Ftv Plutotv Filimo Hdrezka Kinopoisk Kinopub Mubi Mytvsuper Niconico Unext Tvb Tver Rthk Hamivideo Litv Kktv Now Catchplay Streamable Kick Rumble Rutube IqiyiIntl Iyf Gimy Olevod Mudvod Openrec KinoPub Okko Sling Starplus Jwplayer'],
    ['Audio', '音乐与播客', 'Spotify Tidal Soundcloud Bandcamp Lastfm Deezer Musixmatch Radiko Kkbox Pocketcasts Sonemic Metabrainz'],
    ['Games', '游戏与联机', 'Nintendo Epicgames Gog Ea Origin Ubisoft Hoyoverse NeteaseIntl HypergryphIntl KurogamesIntl Yostar XdIntl 2kgames Asobo Bethesda Bluearchive Bohemia Bushiroad Cdprojekt Chesscom Curseforge Cygames Embark Eneba Escapefromtarkov Faceit Fflogs Funpay Gaijin Gamesplanet Garena Ggsel Humblebundle Itchio Johren Konami Lowiro Modrinth Newgrounds Nexon Nexusmods Nikke Osu Pandanet Peppy Playcover Projectmoon Projectpoi Projectsekai Pubg Purikonejp Roblox Rockstar Snk Supercell TakeTwo Trackernetwork Unity Vatsim Vrchat Wargaming Wbgames Ynoproject Zynga'],
    ['Code', '开发工具与软件包', 'Gitlab Codeberg Docker Gitbook Npmjs Python Rust Nodejs Openjsfoundation Java Golang Dart Haskell Scala Swift Ruby V8 Perl Jquery Anaconda Bootstrap Code Codeforces Collabora Electron Gemfury Grafanalabs Hashicorp Homebrew Jfrog Jsdelivr Kubernetes Launchpad Mdn Mongodb Nginx Ngrok Opensourceinsights Pastebin Polymer Qt Readthedocs Redis Sentry Sourceforge Sourcehut Stackexchange Tidelift Virtualbox'],
    ['Systems', '系统与应用下载', 'Linux Ubuntu Archlinux Debian Fedora Redhat Nixos Openwrt Thelinuxfoundation Kernel Canonical DeepinIntl FDroid Apkcombo Apkmirror Apkpure Aptoide Grapheneos Flatpak Snapcraft Termux Xda Vmware Librewolf Okaapps Setapp Iina Madshi Svp Tonec'],
    ['Cloud', '云服务、网络与 CDN', 'Akamai Anexia Bandwagonhost Beget Cdn77 Cloudcone Cloudinary Digitalocean Dmit Flyio Fastly Heroku Hetzner Hurricaneelectric Imgix Infrapedia Limelight Netcup Netlify Oracle Pagecdn Quantil Scaleflex Selectel Stackpath Timeweb Vercel Vultr Xtom Linode Hinet Hkbn Hkt Icable Megafon Pccw Rostelecom Smartone Softbank Telekom Verizon Vodafone Att Giffgaff MtsRu T2Ru Transtelecom'],
    ['Protect', '域名、证书与安全', 'Actalis Adblock Adblockplus Adguard Agilebits Amazontrust Bitwarden Buypass Certinomis Certum Cloudns Comodo Cybertrust Digicert Drweb Entrust Eset Gandi Globalsign GmoInternet Godaddy GroupIb Haveibeenpwned Hcaptcha HinetEca Identrust Kaspersky Lastpass Letsencrypt NicRu PositiveTechnologies Regru Secom Sectigo Spaceship Sslcom Starfieldtech Swisssign Symantec SymantecPki Trustwave Twca Verisign VerisignPki Wisekey Zscaler'],
    ['Mesh', '组网与网络诊断', 'Tailscale Speedtest Openspeedtest TestIpv6 Synology Qnap Teamviewer Mikrotik Ubiquiti Dyna Dynu Noip Softether Tor Torproject Vpngate Nordvpn Ceno Lantern V2ray Remnawave IdecoRu IpipIntl Netcraze'],
    ['Files', '云盘与文件分发', 'Dropbox Mega Terabox Pikpak Cloudconvert Usersdrive 0x0 1337x Btdig Bttzyw Demonoid Nyaa Piratebay Rarbg Rutracker TokyoToshokan'],
    ['Work', '办公、邮件与协作', 'Notion Figma Evernote Protonmail Tutanota Mailcom Mailru Mxroute Spacemail TempMail Zoho Canva Autodesk Salesforce Contentful Intercom Quip Bitrix Localizejs Teamviewer MyofficeRu Framer Webflow Wix Wordpress Zendesk Zeplin'],
    ['Payments', '银行、支付与证券', 'Paypal Stripe Wise Ibkr Visa Mastercard Squareup Futu Itiger Longbridge Schwab Hsbc Standardchartered N26 BocIntl CcbIntl IcbcIntl CiticIntl CmbIntl PinganIntl EastmoneyIntl Fibank Ifast Intuit Otpbank Raiffeisenbank Redotpay Sber Sberbank Straitsx TbankRu'],
    ['Crypto', '数字资产', 'Binance Ethereum Okx Bybit Kraken Gateio Kucoin Bitflyer Coinone Huobi Safepal Trustwallet Deribit Nexo Asproex Bestchange Bitsquare Lighter Localbitcoins Onekey'],
    ['Study', '高校、学术与教育', 'Ieee Elsevier Springer Sciencedirect Clarivate Doi Wiley Cern Cambridge Chegg CityuHk Cuhk Eduhk Hkbu Hkedcity Hku Hkust Polyu Imperialcollege Mit Oup Proquest Taylorfrancis Zotero Archive InternetArchive Archivetoday AnnasArchive Libgen SciHub ZLibrary Codecademy Coursera Udacity Udemy Edx Duolingo Egghead Freecodecamp Khanacademy Masterclass Oreilly Pearson Skillshare Ted W3schools Brilliant Betterexplained Laracasts Nist Embl Tex Wikimedia Translatewiki Wikihow'],
    ['Community', '社区与社交', 'Reddit Bluesky Tumblr Snap Pinterest Quora Medium Vk Misskey MisskeyUniverse Mixi Mastodon Discourse Disqus Gravatar Livejournal Ycombinator Dcard Ptt Lihkg Hkgolden Bahamut Linuxdo Nodeseek V2ex 2ch 4chan 4pda 4plebs 5ch 6park Blogspot Habr Mobile01 Pixnet Miraheze Steemit Stackexchange Fanfiction Fandom Xingrz Dzen Matters'],
    ['Art', '创作、图片与字体', 'Blender Dribbble Deviantart Artstation Flickr Imgur Pixiv Gettyimages Wallhaven Gfycat Imgbb Imagebam Imageshack Postimages Pixhost Casimages Envato Corel Lumion Inshot Glyphs Fontawesome Fonts Fontsinuse Fontshop Monotype Myfonts Typekit Typography Webtype Morisawa Fontexplorer Linotype Jiyukobo Arphic'],
    ['Tech', '硬件与科技', 'Acer Amd Asus Broadcom Canon Cisco Dell Gigabyte Hp Hpe Ibm Intel IntelDev Lg Logitech Motorola Msi Nvidia Panasonic Qualcomm Razer Samsung Westerndigital AnkerIntl OppoIntl XiaomiIntl VivoIntl Anandtech Cnet Techpowerup Techtimes Techcrunch Cnbeta Lifewire Neowin 9to5 Ixbt Idg Dslreports OverclockersRu'],
    ['Shopping', '电商、零售与消费', 'Ebay Shopify Shopee Walmart Costco Target Bestbuy Wish Newegg Coupang Rakuten Ikea JdIntl DewuIntl Amazon Adidas Nike Gucci Hm Louisvuitton Farfetch Muji Miniso Homedepot Wholefoodsmarket SurugaYa Wildberries Ozon Nordstrom Familymart Starbucks Mcdonalds Pchome Ruten Ebuyer Magnit Mvideo Craigslist Avito Sokolov'],
    ['Transport', '交通、旅行与地图', 'Airbnb Booking Aviasales CtripIntl AirchinaIntl Uber DidiIntl Openstreetmap Organicmaps Mapbox Tesla Bmw Volvo Mini Bridgestone Spacex Theboringcompany Hongkongpost Cdek Accuweather Windy Openweather Gismeteo Esri 2gis Mosmetro Whoosh'],
    ['News', '新闻与出版', 'Bbc Cnn Reuters Bloomberg Economist Wsj Cnbc Nytimes Theguardian Ft Forbes Newsmax Dw Rferl Ap Afp Aljazeera Abc 9news Asahi Barrons Cbs CSpan Dailymail Dowjones Fox Huffpost Insider Mainichi Newscorp Nhk Nikkei Nypost Scmp Setn Sankei Thetimes Thesun Thomsonreuters Udn Voanews Yomiuri Zaobao Feedly Inoreader Rsshub Strikingly Oan Meduza Rt Gannett Globo Nationalgeographic Hketgroup Kyodonews Singtaonewscorp Theinitium Voxmedia Huffpost'],
    ['Reading', '阅读、动漫与影视资料', 'Goodreads Books Webnovel Imdb Tmdb Tvdb Metacritic Subscene Bangumi Dandanplay Copymanga Manhuagui Volmoe Archiveofourown Harpercollins Newgrounds Pixiv Reabble Marvel Kodik'],
    ['Base', '基础分区与过滤', 'DomainsCn DomainsWorld DomesticRegion OverseasRegion AdsSafe Adjust Amplitude Addthis Addtoany Taboola Openx Pubmatic Sharethis Segment Ogury']
];
const familyById = new Map();
const secondaryTopics = new Map();
const security = [
    ['Qihoo','360 · 软件与推广'], ['Nav','2345 · 软件与推广'], ['Tool','其他软件与工具'],
    ['Desk','桌面软件与分发'], ['Store','商店应用独立站'], ['Addon','浏览器扩展风险'],
    ['Pua','下载器与推广链路'], ['Depot','下载站整站'], ['Stat','网页统计与跟踪'],
    ['Mobile','应用跟踪与归因'], ['Diag','设备诊断与遥测'], ['Ad','平台广告'], ['Alert','仿冒网站通报']
];
function isControl(id) { return /^PfOpt[A-Z][a-z]+[A-Z][a-z0-9]*$/.test(id); }
function denyOnly(id) { return id === 'PfAdsSafe' || isControl(id); }
const promoted = new Set(['PfSteamStore', 'PfSteamCommunity', 'PfAppleIntelligence']);
for (const [key, label, members] of families)
    for (const name of members.split(' ')) familyById.set('Pf' + name, {key, label});
for (const [key, label, members] of topics) {
    const available = [];
    for (const name of members.split(' ')) {
        const id = 'Pf' + name;
        if (familyById.has(id)) {
            secondaryTopics.set(id, (secondaryTopics.get(id) || '') + ' ' + key + ' ' + label);
            continue;
        }
        familyById.set(id, {key, label});
        available.push(name);
    }
    families.push([key, label, available.join(' ')]);
}

function validCatalog(rows) {
    const seen = new Set();
    const strings = values => Array.isArray(values) && values.every(v => typeof v === 'string' && !/[\x00-\x1f\x7f]/.test(v));
    return Array.isArray(rows) && rows.every(row => {
        if (!row || row.locked || row.private || typeof row.id !== 'string' || !/^Pf[A-Za-z0-9_]+$/.test(row.id) ||
            seen.has(row.id) || !row.label || !strings([row.label]) || !Number.isFinite(row.rank) ||
            typeof row.position !== 'string' || !Object.prototype.hasOwnProperty.call(anchors, row.position) ||
            !strings(row.domains) || !strings(row.ips) || !(row.domains.length + row.ips.length) ||
            (row.aliases != null && !strings(row.aliases))) return false;
        seen.add(row.id);
        return true;
    });
}

return view.extend({
    load() {
        return Promise.all([
            uci.load(config),
            request.get(L.resource('pw2-platform/services.json'), { cache: false }).then(r => {
                if (!r.ok) throw new Error('读取平台目录失败');
                return r.json();
            })
        ]).catch(() => null);
    },

    render(data) {
        if (!data || !validCatalog(data[1]) || !data[1].length) {
            const message = !data ? '未能读取平台目录或 PassWall2 配置。请检查连接后刷新本页。' :
                Array.isArray(data[1]) && !data[1].length ? '平台目录尚无可用服务。请先在分流增强中安装或更新规则。' :
                '平台目录数据无效。请在分流增强中检查规则版本后刷新本页。';
            const reload = E('button', {type:'button', class:'cbi-button'}, '刷新本页');
            reload.addEventListener('click', () => window.location.reload());
            return E('div', {class:'cbi-map'}, [E('h2', {}, '平台出站目录'),
                E('p', {role:'alert'}, [message]), reload,
                E('p', {}, E('a', {href:L.url('admin','services','mt3600be_routing')}, '分流增强'))]);
        }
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
        const native = owner.type === 'sing-box';
        const usesPublished = id => native && (promoted.has(id) || id === 'PfAdsSafe') && !uci.get(config, id);
        // Missing promoted rows use the native feed. An existing row with
        // no assignment explicitly falls through to later rules.
        const originalValue = new Map(entries.map(({id}) => {
            const value = get(id);
            if (usesPublished(id)) return [id, id === 'PfAdsSafe' ? '_blackhole' : '_default'];
            return [id, native && value && denyOnly(id) ? '_blackhole' : value];
        }));
        const fixedConflict = native && (['PfWechat','PfLocalDirect','PfEducationBistu','PfEducationChaoxing',
            'PfEduDirect','PfCnSupplement'].some(id => get(id) && get(id) !== '_direct') ||
            entries.some(({id}) => denyOnly(id) && get(id) && get(id) !== '_blackhole'));
        const familiesInOrder = families.map(([key, label, members]) => ({
            key, label, rows: members.split(' ').map(name => byId.get('Pf' + name)).filter(Boolean)
        })).filter(group => group.rows.length);
        const optional = entries.filter(i => isControl(i.id));
        const ungrouped = new Set(optional);
        for (const [code,label] of security) {
            const rows = optional.filter(i => i.id.startsWith('PfOpt' + code) &&
                /^[A-Z]/.test(i.id.slice(5 + code.length)));
            for (const row of rows) ungrouped.delete(row);
            if (rows.length) familiesInOrder.push({key:'Opt'+code, label, rows, security:true});
        }
        if (ungrouped.size) familiesInOrder.push({key:'OptOther', label:'其他可选拦截', rows:[...ungrouped], security:true});
        const collator = new Intl.Collator('zh-CN', {numeric: true});
        const other = entries.filter(item => !familyById.has(item.id) && !isControl(item.id)).sort((a, b) =>
            collator.compare(a.label, b.label) || a.id.localeCompare(b.id));
        const discovery = {
            Youtube:'油管 视频 流媒体', YoutubeMusic:'油管 音乐', GoogleGemini:'AI', GoogleScholar:'学术 教育',
            GoogleDrive:'网盘 云盘', GoogleGmail:'邮件', GoogleMaps:'地图', Github:'开发', GithubCopilot:'AI 开发',
            Twitter:'社交 推特', Xai:'AI Grok', AppleIntelligence:'AI', Openai:'ChatGPT', Anthropic:'Claude',
            Steam:'游戏', SteamDownloadCn:'游戏下载 国内 CDN', SteamDownloadWorld:'游戏下载 海外 CDN',
            Playstation:'游戏 PSN', Xbox:'游戏', Blizzard:'游戏 战网', Riot:'游戏', MicrosoftCopilot:'AI',
            Onedrive:'网盘 云盘', Tiktok:'视频', Whatsapp:'聊天 通讯', Aws:'云服务', Azure:'云服务'
        };
        const searchable = new Map(entries.map(item => [item.id, [
            item.label, item.id.slice(2), discovery[item.id.slice(2)] || '', secondaryTopics.get(item.id) || '',
            ...(item.aliases || []), ...(item.domains || []), ...(item.ips || [])
        ].join(' ').toLowerCase()]));
        const query = E('input', {type: 'search', class: 'cbi-input-text pfc-search',
            'aria-label': '搜索服务', placeholder: '搜索平台、用途、服务或域名'});
        const scope = E('select', {class:'cbi-input-select pfc-scope', 'aria-label':'显示范围'});
        for (const [value,label] of [['all','全部服务'], ['set','已设置出站'], ['edited','本次修改']])
            scope.add(new Option(label, value));
        if (optional.length) scope.add(new Option('软件与安全 · ' + optional.length, 'security'));
        const collapse = E('button', {type:'button', class:'cbi-button pfc-collapse'}, '收起全部');
        const list = E('div', {class: 'pfc-list'});
        const matches = E('span', {class: 'pfc-muted', role: 'status'});
        const feedback = E('div', {class: 'pfc-message', role: 'alert'});
        const changed = E('span', {class: 'pfc-muted', 'aria-live': 'polite'});
        const reset = E('button', {type: 'button', class: 'cbi-button pfc-reset'}, '撤销本页更改');
        const save = E('button', {type: 'button', class: 'cbi-button cbi-button-apply pfc-save'}, '保存并应用');
        const pageSize = 24;
        const openFamilies = new Set();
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

        function setBusy(value) {
            busy = value;
            updateActions();
            for (const select of list.querySelectorAll('select')) select.disabled = !editable || busy || staged;
        }

        function makeRow(item) {
            const original = originalValue.get(item.id);
            const selected = edits.has(item.id) ? edits.get(item.id) : original;
            const select = E('select', {class: 'cbi-input-select pfc-select',
                'data-rule-id': item.id, 'aria-label': item.label + ' 出站'});
            const control = isControl(item.id);
            const allowed = denyOnly(item.id) ? [['', control ? '沿用现有规则' : choices[0][1]], ['_blackhole', '拦截']] : choices;
            for (const [value, label] of allowed) {
                const published = value && usesPublished(item.id) && value === originalValue.get(item.id);
                select.add(new Option((published ? '沿用发布默认 · ' : '') + label, value));
            }
            // A filtered or paginated redraw must still allow undoing just this row.
            if (!allowed.some(([v]) => v === original))
                select.add(new Option('现有出站 · ' + nodeLabel(original), original));
            select.value = selected;
            select.disabled = !editable || busy || staged;
            const title = E('label', {for: 'pfc-' + item.id, class: 'pfc-name'}, [item.label]);
            select.id = 'pfc-' + item.id;
            const row = E('div', {class: 'pfc-row'}, [title, select]);
            if (control) {
                const hosts = (item.domains || []).map(s => s.replace(/^full:/,'').replace(/^domain:/,'含子域 · '));
                const info = E('details', {class:'pfc-hosts'}, [
                    E('summary', {}, [hosts.length + ' 条域名条件']),
                    E('div', {}, hosts.map(s => E('div', {}, [s])))
                ]);
                row.insertBefore(E('div', {class:'pfc-ident'}, [title,info]), select);
            }
            row.classList.toggle('pfc-edited', edits.has(item.id));
            select.addEventListener('change', () => {
                if (busy || staged || !editable) return;
                if (select.value === original) edits.delete(item.id);
                else edits.set(item.id, select.value);
                row.classList.toggle('pfc-edited', edits.has(item.id));
                feedback.textContent = '';
                if ((scope.value === 'edited' && !edits.has(item.id)) || (scope.value === 'set' && !select.value))
                    renderList();
                else updateActions();
            });
            return row;
        }

        function renderList() {
            const term = query.value.trim().toLowerCase();
            const children = [];
            let total = 0;
            let brand = false, subject = false, guard = false;
            const expandSearch = Boolean(term) || scope.value === 'set' || scope.value === 'edited';
            const inScope = item => scope.value === 'all' || (scope.value === 'edited' ? edits.has(item.id) :
                scope.value === 'security' ? isControl(item.id) :
                Boolean(edits.has(item.id) ? edits.get(item.id) : originalValue.get(item.id)));
            for (const group of familiesInOrder) {
                const allMatch = !term || (group.key + ' ' + group.label).toLowerCase().includes(term);
                const rows = group.rows.filter(row => inScope(row) && (allMatch || searchable.get(row.id).includes(term)));
                if (!rows.length) continue;
                if (group.security) {
                    if (!guard) children.push(E('h3', {class:'pfc-heading'}, '软件与安全'),
                        E('div', {class:'pfc-hint pfc-muted'}, '仅拦截选中的域名。沿用现有规则时，其他过滤仍生效。整站拦截会同时影响普通下载及更新。'));
                    guard = true;
                } else if (topics.some(([key]) => group.key === key)) {
                    if (!subject) children.push(E('h3', {class:'pfc-heading'}, '按用途'));
                    subject = true;
                } else if (!brand) {
                    children.push(E('h3', {class:'pfc-heading'}, '按平台'));
                    brand = true;
                }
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
                details.open = expandSearch || openFamilies.has(group.key);
                fill();
                details.addEventListener('toggle', () => {
                    if (!expandSearch && details.isConnected) {
                        if (details.open) openFamilies.add(group.key);
                        else openFamilies.delete(group.key);
                    }
                    fill();
                });
                children.push(details);
            }
            const remaining = other.filter(item => inScope(item) && (!term || searchable.get(item.id).includes(term)));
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
            matches.textContent = (term || scope.value !== 'all' ? '找到 ' : '共 ') + total + ' 项服务';
            updateActions();
        }

        function prepare(item, value) {
            if (!knownChoices.has(value)) throw new Error('请重新选择「' + item.label + '」的出站。');
            if (denyOnly(item.id) && value !== '' && value !== '_blackhole')
                throw new Error('广告与软件安全规则只允许关闭或拦截。');
            const existing = uci.get(config, item.id);
            if (existing && (existing['.type'] !== 'shunt_rules' || existing.group !== owner.shunt_group ||
                existing.remarks !== item.label)) throw new Error('规则名称冲突，请检查「' + item.label + '」。');
            if (!existing && (value || usesPublished(item.id))) {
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

        function validateCandidate(plans) {
            if (!native) return;
            const available = id => {
                if (!id || id === shunt) return false;
                const target = uci.get(config, id);
                return target && (target['.type'] === 'socks' ||
                    (target['.type'] === 'nodes' && !['_shunt','_iface'].includes(target.protocol)));
            };
            const cn = uci.get(config, 'CN');
            if (!cn || cn['.type'] !== 'shunt_rules' || cn.group !== owner.shunt_group || !cn.remarks || get('CN') !== '_direct')
                throw new Error('请先在 PassWall2 中恢复 CN 规则及其直连出站。');
            if (!available(defaultId))
                throw new Error('请先为 CN 分流选择可用的默认代理节点。');
            const next = new Map(plans.map(p => [p.item.id, p.value]));
            for (const row of uci.sections(config, 'shunt_rules')) {
                const id = row['.name'];
                const choice = next.has(id) ? next.get(id) : get(id);
                if (row.group !== owner.shunt_group || !choice) continue;
                if (!['_direct','_blackhole','_default'].includes(choice) && !available(choice))
                    throw new Error('「' + row.remarks + '」引用的出站不可用。请重新选择出站或关闭此项。');
                if (row.invert === '1' || row.protocol || row.inbound || row.source || row.port ||
                    (row.network && !['tcp,udp','udp,tcp'].includes(row.network)))
                    throw new Error('「' + row.remarks + '」含当前分流增强无法保留的匹配条件。请先在 PassWall2 中核对。');
            }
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
            else if (!anchor) uci.unset(config, shunt, item.id);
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
            setBusy(true);
            feedback.textContent = '';
            try {
                if (pendingPackages(await uci.changes()).length)
                    throw new Error('LuCI 有其他未应用的更改。请先处理，再重新打开目录。');
                if (await remoteSignature() !== initial)
                    throw new Error('PassWall2 配置已变化。请重新打开目录，核对后再保存。');
                const plans = Array.from(edits, ([id, value]) => prepare(byId.get(id), value));
                validateCandidate(plans);
                const labels = new Set();
                for (const {item, anchor} of plans) {
                    if (anchor && labels.has(item.label)) throw new Error('新增服务规则重名，请检查「' + item.label + '」。');
                    if (anchor) labels.add(item.label);
                }
                staged = true;
                uci.set_first(config, 'global', 'flush_set', '1');
                // This firmware skips reordering when the same UCI save also deletes an option.
                // Stage new rules first in that case. Both stages share one checked Apply.
                const removals = plans.filter(plan => !plan.value && get(plan.item.id));
                const split = plans.some(plan => plan.anchor) && removals.length;
                for (const plan of plans) if (!split || plan.value || plan.anchor) assign(plan);
                await saveStage();
                if (split) {
                    for (const plan of removals) assign({item: plan.item, value: ''});
                    await saveStage();
                }
                await ui.changes.init();
                feedback.textContent = '已暂存，正在应用 ' + plans.length + ' 项更改。';
                await ui.changes.apply(true);
            } catch (error) {
                feedback.textContent = (error.message || String(error)) +
                    (staged ? ' 请查看 LuCI 未应用的更改，核对后重新打开本页。' : '');
            } finally {
                setBusy(false);
            }
        }

        query.addEventListener('input', () => { page = 0; renderList(); });
        scope.addEventListener('change', () => { page = 0; renderList(); });
        collapse.addEventListener('click', () => {
            openFamilies.clear();
            for (const item of list.querySelectorAll('details[open]')) item.open = false;
        });
        reset.addEventListener('click', () => {
            if (staged || busy) return;
            edits.clear();
            if (scope.value === 'edited') scope.value = 'all';
            feedback.textContent = '';
            renderList();
        });
        save.addEventListener('click', applyEdits);
        renderList();
        const style = [
            '.pfc{box-sizing:border-box;width:100%;max-width:72rem;margin:1rem auto 2rem;font:inherit;color:inherit}',
            '.pfc *{box-sizing:border-box}.pfc [hidden]{display:none!important}',
            '.pfc-tools,.pfc-actions,.pfc-pages,.pfc-other-head{display:flex;align-items:center;gap:.65rem;flex-wrap:wrap}',
            '.pfc-tools{justify-content:space-between;margin-bottom:.8rem}.pfc-tools .pfc-search{width:min(27rem,100%);max-width:100%;min-height:2.5rem}',
            '.pfc-list{display:grid;gap:.55rem}.pfc-group{border:1px solid rgba(128,139,159,.35);border-radius:.55rem;overflow:hidden}',
            '.pfc-hint{grid-column:1/-1;padding:0 0 .45rem;line-height:1.6}.pfc-ident{min-width:0}.pfc-ident .pfc-hosts{font-size:.9em;overflow-wrap:anywhere}.pfc .pfc-hosts>summary{display:list-item;cursor:pointer;padding:.2rem 0;font-weight:400;background:none;color:inherit;opacity:.8}.pfc-hosts>div{max-height:10rem;overflow:auto}',
            '.pfc-list>.pfc-heading{grid-column:1/-1;font-size:1em;margin:.6rem 0 .15rem;padding:0;background:none;box-shadow:none;border:none;color:inherit}.pfc-tools .pfc-scope{width:auto;min-width:8rem;max-width:100%}',
            '@media(min-width:940px){.pfc-list{grid-template-columns:repeat(2,minmax(0,1fr));align-items:start}.pfc-list>details[open],.pfc-list>section,.pfc-list>.pfc-empty{grid-column:1/-1}}',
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
                ...(fixedConflict ? [E('p', {class:'pfc-hint'},
                    '检测到旧出站与固定策略冲突。分流增强会保持微信、自定义直连和校园服务直连，已启用的广告和软件安全规则只拦截。本页不会自动改写原有选择。')] : []),
                E('div', {class: 'pfc-tools'}, [query, scope, collapse, matches]),
                E('div', {class: 'pfc-actions'}, [changed, reset, save]),
                feedback, list,
                E('p', {}, E('a', {href: L.url('admin/services/passwall2/settings')}, 'PassWall2 基本设置'))
            ])
        ]);
    },
    handleSaveApply: null, handleSave: null, handleReset: null
});
