"""Offline adapter regressions. No core, network, device or real UCI/nft access.

Run with Python and lupa.lua51. RR_RUNTIME_FIXTURE may name a local, unpacked
release directory containing router.tar.gz, router-manifest.json and PW2 lists.
"""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile

from lupa.lua51 import LuaRuntime, LuaError, lua_type

repo = Path(__file__).resolve().parents[1]
engine = repo / 'personal/rules/engine'
dns = (repo / 'personal/dns/mt3600be_dns.lua').as_posix()
fixture = os.environ.get('RR_RUNTIME_FIXTURE')
promoted = ['PfSteamStore', 'PfSteamCommunity', 'PfAppleIntelligence']


def publication():
    if fixture:
        root = Path(fixture)
        meta = json.loads((root / 'router-manifest.json').read_bytes())

        def read(name, digest):
            data = (root / name).read_bytes()
            assert hashlib.sha256(data).hexdigest() == digest
            return json.loads(data)

        lists = [read(name, meta['passwall'][name]['sha256']) for name in ('policy.json', 'catalog.json')]
        archive = root / 'router.tar.gz'
        assert hashlib.sha256(archive.read_bytes()).hexdigest() == meta['router']['sha256']
        with tarfile.open(archive) as pack:
            layout = pack.extractfile('layout.json').read()
            assert hashlib.sha256(layout).hexdigest() == meta['router']['layout_sha256']
            layout = json.loads(layout)
            key = layout['links']['policy.json']
            program = pack.extractfile('objects/' + key).read()
            assert hashlib.sha256(program).hexdigest() == key
        return layout, json.loads(program), *lists

    links = {'policy.json': 'native'}
    order, defaults, catalog = [], [], []

    def entry(name, action):
        return dict(id=name, outbound=action, domains=['full:' + name.lower() + '.invalid'], ips=[])

    def add(name, action='default', part='names', split=False):
        path = ('split/' + name + '.' + part if split else 'sing-box/' + name) + '.srs'
        links[path] = str(len(links))
        item = dict(id=name, priority=len(order) + 1, part=part, outbound=action, file=path)
        if part == 'names':
            item['dns'] = 'adg' if action == 'direct' else 'remote'
        order.append(item)
        if name.startswith('Pf') and name not in promoted and part == 'names':
            defaults.append(entry(name, action))

    add('PfWechat', 'direct', 'ranges', True)
    add('PfWechat', 'direct', split=True)
    add('rtc-cn', 'direct')
    add('firefox-canary', 'reject')
    for region in ('world', 'cn'):
        for part in ('names', 'ranges'):
            add('dns-public-' + region, 'reject', part, True)
    add('dot-doq', 'reject', 'transport')
    add('rtc-world')
    order.append(dict(id='stun-protocol', priority=len(order) + 1, part='protocol', protocol='stun', outbound='default'))
    add('stun-turn-ports', 'default', 'transport')
    for name in ('PfLocalDirect', 'PfEducationBistu', 'PfEducationChaoxing', 'education-direct'):
        add(name, 'direct', split=name in ('PfEducationBistu', 'education-direct'))
    add('PfAdsSafe', 'reject')
    for name in [*promoted, 'PfOverseasRegion', 'microsoft-download-cn', 'PfFigma', 'PfSteam', 'PfYoutube']:
        add(name)
    for idx in range(64):
        add('PfService' + str(idx))
    add('PfDomainsCn', 'direct')
    add('cn-supplement', 'direct', split=True)
    add('PfDomesticRegion', 'direct', 'ranges', True)
    add('cn-ip', 'direct', 'ranges')
    add('non-mainland', 'default', 'ranges', True)
    for row in order:
        if row['part'] == 'transport':
            row['file'] = 'network/' + row['id'] + '.srs'
            links[row['file']] = str(len(links))
    for name in [*promoted, 'PfYoutubeMusic', 'PfNvidia', 'PfMrbeast', 'PfOptQihooHome']:
        catalog.append(entry(name, 'inherit'))
        links['sing-box/' + name + '.srs'] = str(len(links))
    for idx in range(1100):
        links['sing-box/fixture-' + str(idx) + '.srs'] = str(len(links))
    program = dict(schema=2, scope='forwarded-clients', final='default', dns_final='remote', order=order)
    return dict(links=links), program, defaults, catalog


layout, program, defaults, catalog = publication()
published = {r['id']: r for r in defaults + catalog}
lua = LuaRuntime(unpack_returned_tuples=True)


def table(value):
    return lua.table_from(value, recursive=True)


def each(rows):
    return [rows[i + 1] for i in range(len(rows))] if rows else []


files = {'/fixture/layout.json': json.dumps(layout),
         '/fixture/objects/' + layout['links']['policy.json']: json.dumps(program)}
lua.globals().readfile = lambda path: files[path]
lua.globals().parse_json = lambda text: table(json.loads(text))
lua.execute("""
io.open=function(path,mode)
    assert(mode=='rb')
    local text=readfile(path)
    return {read=function()return text end,close=function()end}
end
package.loaded['luci.jsonc']={parse=parse_json}
package.loaded.uci={cursor=function()
    return {
        get_all=function(_,cfg,id) if id=='test' then return mock.node end end,
        get=function(_,cfg,id,k)
            if id=='test' then return mock.node[k] end
            if mock.sections[id] then return 'shunt_rules' end
        end,
        foreach=function(_,cfg,kind,fn)
            if kind=='global' then fn(mock.cfg);return end
            for _,r in ipairs(kind=='nodes' and mock.nodes or mock.rows) do fn(r) end
        end
    }
end}
""")


def module(name):
    return lua.eval('dofile')((engine / name).as_posix())


render, verify, settings, runtime = map(module, ['render.lua', 'verify.lua', 'settings.lua', 'runtime.lua'])
baseline = table(published)
choices = {r['id']: dict(direct='_direct', reject='_blackhole', default='_default', hy2='_default')[r['outbound']]
           for r in defaults}
choices.update(CN='_direct', PfEduDirect='_direct', PfCnSupplement='_direct')


def generate(changed=None, edited=None, family=('UseIPv4', 'UseIPv4'), quic=True, triple=True,
             replace=False, source_only=False):
    cfg = dict(node='test', localhost_proxy='0', remote_dns_detour='remote',
               direct_dns_query_strategy=family[0], remote_dns_query_strategy=family[1])
    node = dict(protocol='_shunt', type='sing-box', shunt_group='CN')
    rows, sections = [], {}
    rules = [dict(action='hijack-dns'), dict(action='sniff')]
    for name, selection in {**choices, **(changed or {})}.items():
        row = {'.name': name, 'remarks': name, 'group': 'CN'}
        rows.append(row)
        sections[name] = True
        if not selection:
            continue
        node[name] = selection
        rule = dict(action='reject') if selection == '_blackhole' else dict(
            action='route', outbound={'_direct': 'direct', '_default': 'proxy'}.get(selection, selection))
        stock = published.get(name, {})
        domains, ips = list(stock.get('domains', [])), list(stock.get('ips', []))
        if name == 'CN':
            ips = ['geoip:cn']
        if name == edited:
            if replace:
                domains, ips = [], []
            domains.append('full:custom.invalid')
            ips.append('192.0.2.55/32')
        if domains:
            row['domain_list'] = '\n'.join(domains)
        if ips:
            row['ip_list'] = '\n'.join(ips)
        for key, terms in [('domain_keyword', domains), ('ip_cidr', ips)]:
            for term in terms:
                kind, _, value = term.partition(':')
                field = dict(full='domain', domain='domain_suffix', regexp='domain_regex').get(kind)
                if kind in ('geoip', 'geosite'):
                    field, value = 'rule_set', kind + '-' + value
                elif kind == 'rule-set':
                    field, value = 'rule_set', 'rs_' + value.rsplit('/', 1)[1].split('.')[0]
                elif not field:
                    field, value = key, term
                rule.setdefault(field, []).append(value)
        rules.append(rule)
    lua.globals().mock = table(dict(cfg=cfg, node=node, rows=rows, sections=sections, nodes=[dict(address='node.invalid')]))
    conf = dict(route=dict(final='proxy', rules=rules), outbounds=[dict(type='direct', tag='direct')] +
                [dict(type='socks', tag=key, server='127.0.0.1', server_port=p)
                 for key, p in [('proxy', 24000), ('other', 24001)]],
                dns=dict(servers=[dict(type='udp', tag='direct', server='127.0.0.1', server_port=3053),
                                  dict(type='https', tag='remote', server='1.1.1.1', path='/dns-query', detour='proxy')]))
    opts = settings.decode(settings.bits(settings.defaults))
    opts.block_foreign_quic, opts.triple_dns = quic, triple
    if source_only:
        return conf
    result, stats = render(table(conf), '/fixture', opts, None, dns, None, baseline)
    assert verify(result, '/fixture', opts, None, stats.local_rules) == stats.assets
    return result, stats, opts


def reject(fn, *args):
    try:
        fn(*args)
    except LuaError:
        return
    raise AssertionError('invalid candidate accepted')


def tagged(c, layer, tag):
    return [(idx, r) for idx, r in enumerate(each(c[layer].rules), 1) if tag in each(r.rule_set)]


def check_runtime():
    for n in (51, 50, 1):
        disable = [k for k in choices if k != 'CN'][:len(choices) - n]
        c, stats, _ = generate(dict.fromkeys(disable, ''))
        assert stats.selected == n and not len(stats.local_rules)
        assert tagged(c, 'route', 'rr2.split.PfWechat.names')[-1][1].outbound == 'direct'
    reject(generate, {'CN': ''})
    for name in ('UserOwn', 'WorldFirst', 'DirectFront', 'ProxyFront', 'ProviderIP', 'CN', 'PfSteam', 'PfYoutubeMusic'):
        direct = name in ('DirectFront', 'CN')
        c, stats, opts = generate({name: '_direct' if direct else 'other'}, name)
        assert len(stats.local_rules) == 2
        for field, value in [('domain', 'custom.invalid'), ('ip_cidr', '192.0.2.55/32')]:
            rows = [r for r in each(c.route.rules) if r.action == 'route' and value in each(r[field])]
            assert len(rows) == 1 and rows[0].outbound == ('direct' if direct else 'other')
        local_dns = next(r for r in each(c.dns.rules) if r.server and 'custom.invalid' in each(r.domain))
        assert local_dns.server == ('direct' if direct else 'rr2-remote-2')
        local_dns.domain[1] = 'lost.invalid'
        reject(verify, c, '/fixture', opts, None, stats.local_rules)
    c, stats, opts = generate({'PfSteam': 'other'}, 'PfSteam', replace=True)
    assert not tagged(c, 'route', 'rr2.group.PfSteam')
    c.route.rules[stats.local_rules[2].index].ip_cidr[1] = '192.0.2.56/32'
    reject(verify, c, '/fixture', opts, None, stats.local_rules)
    for key in ('PfWechat', 'PfLocalDirect', 'PfEducationBistu', 'PfEducationChaoxing', 'PfAdsSafe'):
        ads = key == 'PfAdsSafe'
        c, _, opts = generate({key: '_direct' if ads else '_blackhole'})
        tag = 'rr2.split.' + key + '.names' if key in ('PfWechat', 'PfEducationBistu') else 'rr2.group.' + key
        row = tagged(c, 'route', tag)[-1][1]
        assert (row.action == 'reject' if ads else row.outbound == 'direct')
        row.action, row.outbound = 'route', 'proxy'
        reject(verify, c, '/fixture', opts)
    for key in promoted:
        for change, target in [({}, 'proxy'), ({key: 'other'}, 'other'), ({key: ''}, None)]:
            c, _, _ = generate(change)
            rows = tagged(c, 'route', 'rr2.group.' + key)
            assert (rows[-1][1].outbound if rows else None) == target
            assert bool(tagged(c, 'dns', 'rr2.group.' + key)) == bool(target)
    selected = {r['id']: '_blackhole' if r['id'].startswith('PfOpt') else 'other' for r in catalog}
    c, stats, opts = generate(selected)
    actions = {tag for r in each(c.route.rules) if r.outbound == 'other' for tag in each(r.rule_set)}
    guards = {tag for r in each(c.route.rules) if r.network == 'udp' and r.port == 443 for tag in each(r.rule_set)}
    assert len(actions) == list(selected.values()).count('other') and actions <= guards
    child = tagged(c, 'route', 'rr2.group.PfYoutubeMusic')
    assert child[-1][0] < tagged(c, 'route', 'rr2.group.PfYoutube')[-1][0]
    lua.eval('table.remove')(c.route.rules, child[0][0])
    reject(verify, c, '/fixture', opts)
    for value, quic in [('_direct', True), ('_blackhole', True), ('other', False)]:
        c, _, _ = generate({'PfYoutubeMusic': value}, quic=quic)
        assert len(tagged(c, 'route', 'rr2.group.PfYoutubeMusic')) == 1
    for direct in ('UseIP', 'UseIPv4', 'UseIPv6'):
        for remote in ('UseIP', 'UseIPv4', 'UseIPv6'):
            for triple in (True, False):
                c, _, opts = generate(family=(direct, remote), triple=triple)
                for mode, key in [(direct, 'rr2.split.PfWechat.names'), (remote, 'rr2.group.PfYoutube')]:
                    first = tagged(c, 'dns', key)[0][1]
                    wanted = dict(UseIP=[], UseIPv4=['AAAA'], UseIPv6=['A'])[mode]
                    assert each(first.query_type) == wanted
                if remote != 'UseIP':
                    first.query_type[1] = 'A' if remote == 'UseIPv4' else 'AAAA'
                    reject(verify, c, '/fixture', opts)
    print('PASS row counts, 8 mixed local selectors, protected routes, promoted rows,',
          len(actions), 'optional proxy guards and 18 DNS family/fallback combinations')


def check_ports():
    for mode in ['tproxy', 'redirect']:
        inbound = [dict(tag='dns-in', type='direct', listen='127.0.0.1', listen_port=2002)]
        if mode == 'tproxy':
            inbound.append(dict(tag='tproxy', type='tproxy', listen_port=2001))
        else:
            inbound.extend([dict(tag='redirect_tcp', type='redirect', listen_port=2001),
                            dict(tag='tproxy_udp', type='tproxy', network='udp', listen_port=2001)])
        assert runtime.ports(table(dict(inbounds=inbound)))
        for row in inbound:
            row['listen_port'] += 1
            assert not runtime.ports(table(dict(inbounds=inbound)))
            row['listen_port'] -= 1
    print('PASS two default ACL layouts, shifted proxy and DNS ports rejected')


def check_activation():
    """Exercise the bridge and receipt-bound comparison, including a JSON round trip."""
    def pythonize(value):
        if lua_type(value) != 'table':
            return value
        if len(value):
            return [pythonize(x) for x in each(value)]
        return {k: pythonize(v) for k, v in value.items()}

    current = '/usr/share/routing-rules/current/'
    key = 'a' * 64
    cache = '/tmp/routing-rules-cache/' + key
    tag = layout.get('canonical_tag', 'rules-202612211212-1234567890ab')
    files[current + 'active-slot'] = 'a\n'
    files[current + 'slot-a/router-manifest.json'] = json.dumps(dict(canonical_tag=tag, router=dict(sha256=key)))
    files[current + 'release'] = tag + '\n'
    for name, entries in [('catalog.json', catalog), ('policy.json', defaults)]:
        data = json.dumps(entries)
        files[current + name] = data
        files[current + 'release'] += f'{hashlib.sha256(data.encode()).hexdigest()} {len(data)} {name}\n'
    for path in list(files):
        if path.startswith('/fixture/'):
            files[path.replace('/fixture', cache)] = files[path]
    files['/etc/mt3600be-routing/options.json'] = json.dumps(dict(settings.defaults.items()))
    conf = generate({'PfSteam': 'other'}, 'PfSteam', source_only=True)
    conf['inbounds'] = [dict(tag='dns-in', type='direct', listen='127.0.0.1', listen_port=2002),
                        dict(tag='tproxy', type='tproxy', listen_port=2001)]
    files['input'] = json.dumps(conf)
    g = lua.globals()
    g.cache, g.engine, g.dns_module = cache, engine.as_posix(), dns
    g.checksum = lambda p: hashlib.sha256(files[p].encode()).hexdigest()
    g.stringify = lambda v, *_: json.dumps(pythonize(v))
    g.writefile = lambda p, v: files.__setitem__(p, v)
    lua.execute("""
        local load,open=dofile,io.open
        local home='/usr/libexec/routing-rules/engine/'
        function dofile(path)
            if path:sub(1,#home)==home then
                if path==home..'mt3600be_dns.lua' then return load(dns_module) end
                return load(engine..'/'..path:sub(#home+1))
            end
            return load(path)
        end
        io.open=function(path,mode)
            if mode=='rb' then return open(path,mode) end
            assert(path=='output' and mode=='wb')
            return {write=function(_,s) writefile(path,s);return true end,close=function()return true end}
        end
        io.popen=function(cmd)
            local path=cmd:match('^sha256sum (.+)$')
            assert(path or cmd:find(home..'pack.sh cache ',1,true))
            return {read=function()return path and checksum(path)..'  '..path or cache end,close=function()end}
        end
        os.execute=function(cmd) assert(cmd==home..'state.sh integrity');return integrity end
        os.exit=function()error('bridge refused')end
        io.stderr={write=function()end}
        package.loaded['luci.jsonc'].stringify=stringify
        function print(v) result=v end
        function bridge(ok)
            integrity=ok and 0 or 256;arg={'render','input','output'};result=nil
            dofile(home..'bridge.lua')
            return result
        end
    """)
    reject(g.bridge, False)
    assert 'output' not in files and g.bridge(True) == 'engine'
    result = json.loads(files['output'])
    assert any(r.get('outbound') == 'other' and 'custom.invalid' in r.get('domain', []) for r in result['route']['rules'])
    files[current + 'policy.json'] += ' '
    reject(g.bridge, True)
    print('PASS default ACL activation, stock checks, JSON round trip and changed receipt data refused')


def check_rpc():
    test = LuaRuntime(unpack_returned_tuples=True)
    test.execute("""
        real_dofile=dofile
        dofile=function(path)
            assert(path:match('/settings.lua$'))
            return {load=function()return {startup_guard=false}end,defaults={},
                read=function()end,tag=function()end,bits=function()return '00101000200' end,
                decode=function()return {} end,mode=function(v)return v end}
        end
        package.loaded['luci.jsonc']={stringify=function(v)return v end,parse=function()
            return {operation='install',revision=string.rep('a',24),mode='tproxy',bits='00101000200'}
        end}
        package.loaded.uci={cursor=function()return {foreach=function()end}end}
        io.read=function()return '{}' end
        os.execute=function(cmd)
            if cmd:find('/tmp/mt3600be-core-hold',1,true) then return core_pending and 256 or 0 end
            assert(cmd:find('! -e /usr/share/routing-rules/.pending',1,true))
            assert(cmd:find('! -L /usr/share/routing-rules/.pending',1,true))
            return pending and 256 or 0
        end
        io.popen=function(cmd)
            assert(cmd:match('/state.sh info$'),'unexpected submit')
            return {close=function()end,read=function()
                return string.rep('a',24),'clean','open','normal','manual','inactive','1.14.9','intact',
                    apply_pending and 'pending' or 'idle'
            end}
        end
        function print(v) response=v end
        function rpc(path,method,journal)
            pending=journal;arg={'call',method};real_dofile(path);return response
        end
    """)
    path = (engine / 'rpc.lua').as_posix()
    for pending in (False, True):
        state = test.globals().rpc(path, 'status', pending)
        assert state.pending is False and state.recoveryPending is pending and state.active is False
    assert test.globals().rpc(path, 'submit', True).error == 'recovery'
    test.globals().apply_pending = True
    state = test.globals().rpc(path, 'status', False)
    assert state.applyPending and state.recoveryPending and not state.corePending and not state.pending
    assert test.globals().rpc(path, 'submit', False).error == 'recovery'
    test.globals().apply_pending = False
    test.globals().core_pending = True
    state = test.globals().rpc(path, 'status', False)
    assert state.corePending and state.recoveryPending
    assert test.globals().rpc(path, 'submit', False).error == 'recovery'
    print('PASS pending recovery separated from UCI edits, submissions refused')


def check_shell(tmp):
    bash = 'C:/Program Files/Git/bin/bash.exe' if os.name == 'nt' else shutil.which('bash')

    def source(name):
        return (engine / name).read_text(encoding='utf-8')

    def run(body, args=(), code=0, **env):
        proc = subprocess.run([bash, '--noprofile', '--norc', '-s', '--', *args], input=body, cwd=tmp,
                              env={**os.environ, **env}, encoding='utf-8', capture_output=True, timeout=12)
        assert proc.returncode == code, (args, env, proc.returncode, proc.stdout, proc.stderr)
        return proc.stdout.strip(), proc.stderr.strip()

    guard = source('protect.sh').replace('/etc/mt3600be-routing', '.').replace('/usr/libexec/routing-rules/engine', '.')
    guard = guard.replace('"$here/protect.sh" on', '"$BASH" --noprofile --norc "$here/protect.sh" on')
    guard = """
lua() {
    case "$setting" in unreadable) echo 0;return 1;; *) echo "$setting";; esac
}
nft() {
    case "$*" in
        'list table ip mt3600be_lan_guard') test -f active ;;
        'list chain ip mt3600be_lan_guard rr_lan_v1') test -f active && echo 'counter packets 0 bytes 0 drop' ;;
        'list chain ip mt3600be_lan_guard rr_dns_v1') test -f active && echo 'dport 53 counter packets 0 bytes 0 drop' ;;
        '-c -f -') cat >/dev/null; test ! -f fail ;;
        '-f -') cat >/dev/null; touch active ;;
        'delete table ip mt3600be_lan_guard') echo removed; rm -f active ;;
        *) return 4 ;;
    esac
}
""" + guard
    (tmp / 'protect.sh').write_bytes(guard.encode())
    active, marker = tmp / 'active', tmp / 'startup-guard'
    active.touch()
    run(guard, ['sync'], code=1, setting='unreadable')
    assert active.exists() and not marker.exists()
    run(guard, ['sync'], setting='1')
    assert active.exists() and marker.read_text().strip() == '1'
    run(guard, ['off'], setting='0')
    assert not active.exists() and marker.read_text().strip() == '1'
    run(guard, ['sync'], code=1, setting='unreadable')
    assert active.exists()
    run(guard, ['sync'], code=1, setting='malformed')
    assert active.exists() and marker.read_text().strip() == '1'
    active.unlink()
    (tmp / 'fail').touch()
    _, err = run(guard, ['sync'], code=3, setting='unreadable')
    assert 'restoration failed' in err and not active.exists()
    active.touch()
    run(guard, ['sync'], setting='0')
    assert not active.exists() and marker.read_text().strip() == '0'

    forwarding = """
nft() {
    case "$*" in
        *PSW2_MANGLE)
            echo 'udp dport 443 tproxy ip to :2001'
            if [ "$mode" = tproxy ];then echo 'tcp dport 443 tproxy ip to :2001';fi ;;
        *PSW2_NAT) echo 'tcp dport 443 redirect to :2001' ;;
        *PSW2_DNS)
            echo 'meta l4proto udp udp dport 53 counter redirect to :2005'
            echo "meta l4proto $proto $proto dport 53 counter redirect to :$port" ;;
    esac
}
ip() {
    case "$*" in
        '-4 route show table 999') echo "local default dev $dev scope host" ;;
        '-4 rule show') echo "100: from all fwmark 0x50005732 lookup $lookup" ;;
    esac
}
""" + source('state.sh')
    good = dict(mode='tproxy', proto='tcp', port='2005', dev='lo', lookup='999')
    for mode in ('tproxy', 'redirect'):
        assert run(forwarding, ['forwarding'], **{**good, 'mode': mode})[0] == mode
    for bad in [dict(proto='udp'), dict(port='20050'), dict(dev='eth1'), dict(lookup='9999')]:
        assert run(forwarding, ['forwarding'], code=1, **{**good, **bad})[0] == ''
    assert 'forwarding || echo inactive' in source('state.sh')
    assert 'state.sh" forwarding' in source('health.sh')

    cache = source('dns-cache.sh')
    check = 'set -eu\nd=./acl\n' + cache[cache.index("    awk '/^["):cache.index('    ;;')]
    for port, code in [('port=2005', 0), ('port=2006', 1), ('', 1), ('port=2005\nport=2005', 1)]:
        (tmp / 'acl.conf').write_bytes((port + '\nserver=127.0.0.1#2002\n').encode())
        run(check, code=code)

    launcher = source('launch-core.sh').replace('/usr/libexec/routing-rules/engine', '.')
    launcher = launcher.replace('/tmp/etc/passwall2/acl/acl_default.json', './acl.json')
    launcher = launcher.replace('/tmp/mt3600be-routing', './run').replace('/usr/share/routing-rules', '.')
    launcher = launcher.replace('/usr/bin/sing-box', './unused').replace('"$home/state.sh" integrity', 'false')
    (tmp / 'acl.json').write_bytes(b'{}')
    (tmp / 'run').mkdir()
    (tmp / 'run/prepared').touch()
    args = ['run', '-c', './acl.json']
    assert 'incompatible PassWall2' in run(launcher, args, code=1)[1]
    (tmp / '.pending').mkdir()
    assert 'recovery required' in run(launcher, args, code=1)[1]
    (tmp / 'run/transaction-ready').write_bytes(b'ready\n')
    assert 'incompatible PassWall2' in run(launcher, args, code=1)[1]
    print('PASS guard sync and cold-start errors, forwarding, dnsmasq ports and launch checks')


if __name__ == '__main__':
    check_runtime()
    check_ports()
    check_activation()
    check_rpc()
    with tempfile.TemporaryDirectory(dir=repo / 'tests') as directory:
        check_shell(Path(directory))
