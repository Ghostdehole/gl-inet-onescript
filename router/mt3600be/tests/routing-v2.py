"""Use a content-pinned public publication, Lua 5.1 and real sing-box checks, no router data."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile
import urllib.request
from lupa.lua51 import LuaRuntime, lua_type, LuaError

repo = Path(__file__).resolve().parents[1]
v2 = repo / 'personal/rules/v2'
feed = 'feeds-v1-202612112204-00188fcced15-0a44e90bb9d63747'
base = 'https://github.com/Ghostdehole/routing-rules/releases/download/' + feed
digest = 'cdd6f3f82a167e6b7a6aad484ac15cee5d5b71274e808fccc9ab9f72a1e84b86'
targets = {
    '1.14.9': 'c2fb424dcdea87e0e17df60dfc87d42bed3e729c8b5ef01d3343c26ac3509f71',
    '1.14.7': 'eeefe94753321ecf679d5f12e5e7c287889304be50a7185b975a55a6e900fc39'
}


def fetch(url, dst, pin):
    with urllib.request.urlopen(url, timeout=90) as source:
        data = source.read(48 * 1024 * 1024)
    assert hashlib.sha256(data).hexdigest() == pin
    dst.write_bytes(data)


def get_core(root, version):
    local = os.environ.get('MT_CORE_' + version.replace('.', '_'))
    if local:
        path = Path(local)
    else:
        name = f'sing-box-{version}-linux-amd64-musl'
        url = f'https://github.com/SagerNet/sing-box/releases/download/v{version}/{name}.tar.gz'
        fetch(url, root / 'core.tgz', targets[version])
        with tarfile.open(root / 'core.tgz') as t:
            path = root / name
            path.write_bytes(t.extractfile(name + '/sing-box').read())
            path.chmod(0o700)
    assert subprocess.check_output([path, 'version'], text=True).splitlines()[0] == 'sing-box version ' + version
    return path


def materialize(root):
    pack = Path(os.environ.get('MT_PACK', root / 'router-v2.tar.gz'))
    if 'MT_PACK' not in os.environ:
        fetch(base + '/router-v2.tar.gz', pack, digest)
    assert hashlib.sha256(pack.read_bytes()).hexdigest() == digest
    with tarfile.open(pack) as t:
        for member in t:
            assert member.isfile() and re.fullmatch(r'layout\.json|objects/[0-9a-f]{64}', member.name)
            p = root / member.name
            p.parent.mkdir(exist_ok=True)
            data = t.extractfile(member).read()
            if member.name != 'layout.json':
                assert hashlib.sha256(data).hexdigest() == p.name
            p.write_bytes(data)
    layout = json.loads((root/'layout.json').read_bytes())
    return json.loads((root/'objects'/layout['links']['v2/policy.json']).read_bytes())


def fixture(program):
    g = {'node':'test', 'localhost_proxy':'0', 'remote_dns_detour':'remote', 'remote_dns_query_strategy':'UseIPv4'}
    node = {'protocol':'_shunt', 'type':'sing-box', 'shunt_group':'CN'}
    rows = []
    servers = [dict(type='udp', tag='direct', server='127.0.0.1', server_port=3053),
               dict(type='https', tag='remote', server='1.1.1.1', path='/dns-query', detour='proxy')]
    rules = [dict(action='hijack-dns', inbound='dns'),dict(action='sniff')]
    for row in program['order'] + [dict(id='CN',outbound='direct'),dict(id='WorldFirst',outbound='default')]:
        name = row['id']
        if name in node or not (name.startswith('Pf') or name in ('CN','WorldFirst')):
            continue
        action = row['outbound']
        node[name] = dict(direct='_direct', reject='_blackhole', default='_default', hy2='video')[action]
        rows.append({'.name':name,'remarks':name,'group':'CN'})
        rules.append(dict(action='reject') if action=='reject' else
                     dict(action='route', domain=[name.lower()+'.example'], outbound=dict(
                         direct='direct', default='proxy',hy2='video')[action]))
    uci = dict(global_row=g,node=node,rows=rows,nodes=[dict(address='example-node.invalid')])
    conf = dict(inbounds=[dict(type='direct',listen='127.0.0.1',listen_port=23162,tag='dns')],
                outbounds=[dict(type='direct',tag='direct')]+[
                    dict(type='socks',tag=name,server='127.0.0.1',server_port=port)
                    for name,port in (('proxy',22400),('video',22401))],
                route=dict(final='proxy',rules=rules),dns=dict(servers=servers))
    return uci,conf


def pythonize(v):
    if lua_type(v) != 'table': return v
    if len(v): return [pythonize(v[i+1]) for i in range(len(v))]
    return {k:pythonize(w) for k,w in v.items()}


def expect_error(fn,*args):
    try: fn(*args)
    except LuaError: return
    raise AssertionError('bad input accepted')


with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    program = materialize(tmp)
    cores = {version:get_core(tmp,version) for version in targets}
    ui, native = fixture(program)
    lua = LuaRuntime(unpack_returned_tuples=True)
    for f in v2.glob('*.lua'):
        assert lua.eval('function(p) return type(loadfile(p)) end')(f.as_posix()) == 'function', f
    lua.globals().mock = lua.table_from(ui,recursive=True)
    lua.globals().parse_json=lambda s:lua.table_from(json.loads(s),recursive=True)
    lua.execute("""
        package.loaded["luci.jsonc"]={parse=parse_json}
        package.loaded.uci={cursor=function()
            return {
                get_all=function(_,cfg,id) if id=="test" then return mock.node end end,
                get=function(_,cfg,id,k) if id=='test' then return mock.node[k] end end,
                foreach=function(_,cfg,kind,func)
                    if kind=="global" then func(mock.global_row);return end
                    for _,row in ipairs(kind=="nodes" and mock.nodes or mock.rows) do func(row) end
                end
            }
        end}
    """)
    read = lambda name:lua.eval('dofile')((v2/name).as_posix())
    render, verify, settings = read('render.lua'),read('verify.lua'),read('settings.lua')
    cache = tmp.as_posix()
    dns = (repo/'personal/dns/mt3600be_dns.lua').as_posix()
    assert settings.bits(settings.defaults)=='0011010'
    for bad in ('',True,'111','11111121','0000000;', '1234567'):
        expect_error(settings.decode,bad)
    for i in range(128):
        bits = f'{i:07b}'
        assert settings.bits(settings.decode(bits))==bits
    checks=0
    for i in range(64):
        bits = f'{i:06b}0'
        options=settings.decode(bits)
        obj,stats=render(lua.table_from(native,recursive=True),cache,options,None,dns)
        assert verify(obj,cache,options)==stats.assets and stats.assets>=1100
        res=pythonize(obj)
        assert res['dns']['rules'][0]['domain']==['example-node.invalid']
        assert res['dns']['rules'][0]['server']=='direct'
        assert res['dns']['final']=='remote'
        rules=res['route']['rules']
        assert any('rr2.group.PfYoutube' in r.get('rule_set',[]) and r.get('outbound')=='video' for r in rules)
        assert any('rr2.split.PfWechat.names' in r.get('rule_set',[]) and r.get('outbound')=='direct' for r in rules)
        assert all(r.get('port')!=443 or 'rr2.split.PfWechat.names' not in r.get('rule_set',[]) for r in rules)
        cfg=tmp/'check.json'
        cfg.write_text(json.dumps(res),encoding='utf-8')
        for version,core in cores.items():
            subprocess.run([core,'check','-c',cfg],check=True,stdout=subprocess.DEVNULL)
            checks+=1
        if i==0:
            obj.dns.final='direct'
            expect_error(verify,obj,cache,options)
    print('PASS',checks,'real core checks, 32 rule combinations x 2 DNS policies x 2 core versions,',stats.assets,'V2 sets')
