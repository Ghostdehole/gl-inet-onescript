"""Use a content-pinned public publication, Lua 5.1 and real sing-box checks, no router data."""
import hashlib
import gzip
import json
import os
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile
import urllib.request
import zipfile
from concurrent.futures import ThreadPoolExecutor
from lupa.lua51 import LuaRuntime, lua_type, LuaError
from native_dns import altered_configs, check_dns
from native_route import check_routes

repo = Path(__file__).resolve().parents[1]
engine = repo / 'personal/rules/engine'
download = 'https://github.com/Ghostdehole/routing-rules/releases/download/'
targets = {
    '1.14.11': '95f82cd869cb8589c8f76964bfb9d6ec9eb60cfc16bcaf6ba9c16cba5378036e',
    '1.14.9': 'c2fb424dcdea87e0e17df60dfc87d42bed3e729c8b5ef01d3343c26ac3509f71',
    '1.14.7': 'eeefe94753321ecf679d5f12e5e7c287889304be50a7185b975a55a6e900fc39'
}
xray_targets = {
    '26.11.9': 'b651f7e1d9966ee2c1b1ee1bf8b52c72771824d3065dce96bbc8bcc19ed95f82',
    '26.12.22': '70d9c5eaee8950b117c1a00ee118ae1e65d3bfd4217c7447a4b37b0cb9d7d34e',
}


def fetch(url, dst, pin):
    import time
    for attempt in range(3):
        try:
            with urllib.request.urlopen(url, timeout=90) as source:
                data = source.read(48 * 1024 * 1024)
            assert hashlib.sha256(data).hexdigest() == pin
            dst.write_bytes(data)
            return
        except (OSError,TimeoutError):
            if attempt==2:raise
            time.sleep(2**attempt)


def paired(root):
    """Resolve once, pin by GitHub asset digest, never mix moving branch heads."""
    if 'MT_PACK' in os.environ:
        d=Path(os.environ['MT_CORE_HOME'])
        pins={'index.json':d/'export/clients/index.json','SHA256SUMS':d/'export/data/SHA256SUMS'}
        index=json.loads(pins['index.json'].read_bytes())
        name=Path(os.environ['MT_PACK']).with_name('router-manifest.json')
        return (index['feed_tag'],download+index['canonical_tag'],
                json.loads(name.read_bytes())['router']['sha256'],
                {k:hashlib.sha256(f.read_bytes()).hexdigest() for k,f in pins.items()})
    from time import sleep
    api='https://api.github.com/repos/Ghostdehole/routing-rules/releases/latest'
    for attempt in range(3):
        try:
            if 'MT_RELEASE_METADATA' in os.environ:
                meta=json.loads(Path(os.environ['MT_RELEASE_METADATA']).read_bytes())
                break
            with urllib.request.urlopen(api, timeout=45) as source:
                meta=json.load(source)
            break
        except OSError:
            if attempt==2:raise
            sleep(2**attempt)
    tag=meta['tag_name']
    assert re.fullmatch('rules-[0-9]{12}-[a-f0-9]{12}',tag) and not meta['draft'] and not meta['prerelease']
    pins={f['name']:f['digest'].removeprefix('sha256:') for f in meta['assets']}
    assert len(pins)==len(meta['assets']) and all(re.fullmatch('[a-f0-9]{64}',v) for v in pins.values())
    base=download+tag
    fetch(base+'/release.json',root/'release.json',pins.pop('release.json'))
    release=json.loads((root/'release.json').read_bytes())
    assert release['sha256']==pins and release['refs']['canonical']==tag
    refs=release['refs']
    feed,sidecar=refs['feed'],refs['extensions']
    for prefix,value in [('feeds-',feed),('extensions-',sidecar)]:
        assert re.fullmatch(prefix+tag[6:]+'-[a-f0-9]{16}',value)
    print('Pinned',tag,feed,sidecar,flush=True)
    path=root/'filters'
    (path/'sing-box').mkdir(parents=True)
    raw='https://raw.githubusercontent.com/Ghostdehole/routing-rules/'+sidecar+'/'
    fetch(base+'/router-manifest.json',root/'router-manifest.json',pins['router-manifest.json'])
    assert pins['extensions-index.json']==refs['extensions_index_sha256']
    fetch(raw+'index.json',path/'index.json',refs['extensions_index_sha256'])
    data=json.loads((path/'index.json').read_bytes())
    assert data['tag']==sidecar and data['core']['feed_tag']==feed
    def part(f):
        assert re.fullmatch(r'sing-box/[a-z0-9-]+\.srs',f['path'])
        fetch(raw+f['path'],path/f['path'],f['sha256'])
    with ThreadPoolExecutor(4) as group:
        list(group.map(part,[s['files']['srs'] for key in ('balanced-combined','global-pro','cn-app-lite','phishing-active')
                             for s in data['groups'][key]['shards']]+
                            [g['files']['srs'] for g in data['groups']['balanced-combined']['ad_guards']]))
    os.environ['MT_FILTERS']=str(path)
    return feed,base,pins['router.tar.gz'],{'index.json':refs['feed_index_sha256'],'SHA256SUMS':pins['feed-SHA256SUMS']}


def xray_check(root,mf):
    where=root/'xray-only'
    where.mkdir()
    for name in ['geosite.dat','geoip.dat']:
        d=mf['passwall'][name]
        if os.environ.get('MT_CORE_HOME'):
            data=(Path(os.environ['MT_CORE_HOME'])/'dist'/name).read_bytes()
            assert hashlib.sha256(data).hexdigest()==d['sha256']
            (where/name).write_bytes(data)
        else:
            assert d['url']=='https://github.com/Ghostdehole/routing-rules/releases/download/'+mf['canonical_tag']+'/'+name
            fetch(d['url'],where/name,d['sha256'])
    cfg=root/'xray.json'
    cfg.write_text((engine/'xray.sh').read_text().split("<<'JSON'\n")[1].split('\nJSON')[0])
    env=dict(os.environ,XRAY_LOCATION_ASSET=str(where))
    binaries={}
    local=os.environ.get('MT_XRAY')
    for version,pin in xray_targets.items():
        if local:
            # MT_XRAY suppresses both executable downloads. The second local reader is optional.
            path=local if version=='26.11.9' else os.environ.get('MT_XRAY_26_12_22')
            if not path:
                continue
            binary=Path(path).resolve()
        else:
            binary=root/f'xray-{version}'
            archive=root/f'xray-{version}.zip'
            fetch(f'https://github.com/XTLS/Xray-core/releases/download/v{version}/Xray-linux-64.zip',
                  archive,pin)
            with zipfile.ZipFile(archive) as f:
                binary.write_bytes(f.read('xray'))
            binary.chmod(0o700)
        assert subprocess.check_output([binary,'version'],text=True).split()[1]==version
        cmd=[binary,'run','-test','-c',cfg]
        subprocess.run(cmd,env=env,check=True,capture_output=True,cwd=where)
        for name in ('geoip.dat','geosite.dat'):
            asset=where/name
            original=asset.read_bytes()
            try:
                asset.write_bytes(b'broken')
                result=subprocess.run(cmd,env=env,capture_output=True,cwd=where)
                assert result.returncode!=0, f'Xray {version} accepted damaged {name}'
            finally:
                asset.write_bytes(original)
        binaries[version]=binary
        print('PASS isolated Xray',version,'and damaged GeoIP/GeoSite refusal')
    # Exercise the storage transaction with the release's Mux-compatible Xray.
    return binaries['26.11.9']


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
    pack = Path(os.environ.get('MT_PACK', root / 'router.tar.gz'))
    if 'MT_PACK' not in os.environ:
        fetch(base + '/router.tar.gz', pack, digest)
    assert hashlib.sha256(pack.read_bytes()).hexdigest() == os.environ.get('MT_PACK_SHA256', digest)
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
    return json.loads((root/'objects'/layout['links']['policy.json']).read_bytes())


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


def pack_test(tmp,lua,cache,meta,receipt,archive):
    # Exercise the real router reader against a signed-off GH snapshot, not an
    # approximation based on file magic. Lua file:read operates on byte strings.
    root=tmp/'extract'
    (root/'objects').mkdir(parents=True)
    layout=json.loads((tmp/'layout.json').read_bytes())
    assert meta['router']['sha256']==hashlib.sha256(archive.read_bytes()).hexdigest()
    assert meta['router']['layout_sha256']==hashlib.sha256((tmp/'layout.json').read_bytes()).hexdigest()
    paths=[(tmp/'meta.json'),(tmp/'receipt'),tmp/'body.tar',root]
    paths[0].write_text(json.dumps(meta))
    paths[1].write_bytes(receipt.encode())
    paths[2].write_bytes(gzip.decompress(archive.read_bytes()))
    def call(op,*params):
        lua.globals().arg=lua.table_from([op]+[p.as_posix() for p in params])
        lua.eval('dofile')((engine/'bundle.lua').as_posix())
    lua.execute('print=function(s) end')
    call('unpack',*paths)
    assert (root/'layout.json').read_bytes()==(tmp/'layout.json').read_bytes()
    assert len(list((root/'objects').iterdir()))==meta['router']['objects']
    for path in (root/'objects').iterdir(): assert hashlib.sha256(path.read_bytes()).hexdigest()==path.name
    call('checkcache',paths[0],paths[1],root)
    call('xray',*paths[:2])
    refs=tmp/'refs'
    refs.write_bytes(('\n'.join(layout['selectors'])+'\n').encode())
    call('references',*paths[:2],root,refs)
    refs.write_bytes(b'geosite-unverified-fixture\n')
    expect_error(call,'references',*paths[:2],root,refs)
    paths[1].write_bytes(receipt.rsplit('\n',2)[0].encode()+b'\n')
    expect_error(call,'manifest',*paths[:2])
    paths[1].write_bytes(receipt.encode())
    for name in ('geoip.dat','geosite.dat'):
        v=meta['passwall'][name]
        with paths[1].open('ab') as f: f.write(f"{v['sha256']} {v['bytes']} {name}\n".encode())
    call('manifest',*paths[:2])
    meta['native']['dat_sha256']['geoip.dat']='0'*64
    paths[0].write_text(json.dumps(meta))
    expect_error(call,'manifest',*paths[:2])


with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    feed,base,digest,pins=paired(tmp)
    program = materialize(tmp)
    cores = {version:get_core(tmp,version) for version in targets}
    ui, native = fixture(program)
    mapping = json.loads((tmp/'layout.json').read_bytes()).get('selectors')
    if mapping:
        assert len(mapping) >= 1000
        # Stock PW2 generates these paths even with no DAT or cached SRS.
        for prefix,label,anchor in [('geosite','google','WorldFirst'),('geoip','google','ProviderIP')]:
            if not any(r['.name']==anchor for r in ui['rows']):
                ui['rows'].append({'.name':anchor,'remarks':anchor,'group':'CN'})
                ui['node'][anchor]='_default'
                native['route']['rules'].append(dict(action='route',outbound='proxy'))
            pos=next(i for i,r in enumerate(ui['rows']) if r['.name']==anchor)
            key=prefix+'-'+label
            native['route']['rules'][pos+2]['rule_set']=[key]
            native['route'].setdefault('rule_set',[]).append(dict(tag=key,type='local',format='binary',
                path='/tmp/etc/passwall2_tmp/singbox_srss/'+key+'.srs'))
    lua = LuaRuntime(unpack_returned_tuples=True)
    for f in engine.glob('*.lua'):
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
    read = lambda name:lua.eval('dofile')((engine/name).as_posix())
    render, verify, settings = read('render.lua'),read('verify.lua'),read('settings.lua')
    cache = tmp.as_posix()
    if mapping:
        pack=Path(os.environ.get('MT_PACK',tmp/'router.tar.gz'))
        mf=Path(os.environ.get('MT_MANIFEST',pack.with_name('router-manifest.json')))
        meta=json.loads(mf.read_bytes())
        xr=xray_check(tmp,meta)
        receipt=meta['canonical_tag']+'\n'+''.join(
            f"{v['sha256']} {v['bytes']} {k}\n" for k,v in meta['passwall'].items() if not k.endswith('.dat'))
        pack_test(tmp,lua,cache,meta,receipt,pack)
        lua.execute("collectgarbage('collect')")
        from native_storage import storage
        storage(tmp,engine,cores['1.14.11'],xr,mf,pack,receipt,tmp/'xray-only',fetch,base,feed,pins)
    dns = (repo/'personal/dns/mt3600be_dns.lua').as_posix()
    default='00101000200'
    assert settings.bits(settings.defaults)==default
    settings_path=tmp/'options.json'
    defaults=pythonize(settings.defaults)
    settings_path.write_text(json.dumps(defaults))
    assert settings.bits(settings.load(settings_path.as_posix()))==default
    for key, value in [('encrypted_dns_world','direct'),('encrypted_dns_853','direct'),
                       ('encrypted_dns_cn',''), ('encrypted_dns_cn',True), ('extra_ads',1),
                       ('balanced_filter',None), ('unknown_key',False)]:
        settings_path.write_text(json.dumps({**defaults,key:value}))
        expect_error(settings.load,settings_path.as_posix())
    for bad in ('',True,'111','001101000','00000000;00','00000200111','00000000202',
                '00000000220','00000000300','000000000000'):
        expect_error(settings.decode,bad)
    modes=[a+b+c for a in '012' for b in '01' for c in '01']
    for i in range(256):
        for mode in modes:
            bits = f'{i:08b}'+mode
            assert settings.bits(settings.decode(bits))==bits
    print('PASS 3072 settings combinations and invalid input rejection')
    checks=0
    probes=0
    route_probes=0
    # Deliberately present wide selectors first in UCI. The signed policy
    # places deny-only controls before filters and registries after products.
    def with_choices(use_ads):
        chosen,config=fixture(program)
        if not use_ads:
            i=next(i for i,n in enumerate(chosen['rows']) if n['.name']=='PfAdsSafe')
            del chosen['rows'][i],config['route']['rules'][i+2],chosen['node']['PfAdsSafe']
        for name in ('PfGoogleRegistryTld','PfAlphabet','PfYoutubeMusic','PfAppleUpdate','PfOptQihooHome'):
            if name in chosen['node']: continue
            deny=name.startswith('PfOpt')
            chosen['node'][name]='_blackhole' if deny else '_default'
            chosen['rows'].append({'.name':name,'remarks':name,'group':'CN'})
            config['route']['rules'].append(dict(action='reject' if deny else 'route',
                domain=['synthetic.invalid'],**({} if deny else {'outbound':'proxy'})))
        return chosen,config
    links=json.loads((tmp/'layout.json').read_bytes())['links']
    if all('sing-box/'+key+'.srs' in links for key in
           ('PfGoogleRegistryTld','PfAlphabet','PfYoutubeMusic','PfAppleUpdate','PfOptQihooHome')):
        def extra_order(options,parts=None):
            for use_ads in (True,False):
                chosen,config=with_choices(use_ads)
                lua.globals().mock=lua.table_from(chosen,recursive=True)
                obj,stats=render(lua.table_from(config,recursive=True),cache,options,None,dns,parts)
                assert verify(obj,cache,options,parts)==stats.assets
                result=pythonize(obj)
                for section in ('route','dns'):
                    rr=result[section]['rules']
                    def at(key):
                        return next(i for i,r in enumerate(rr) if key in r.get('rule_set',[]))
                    def group(key):return at('rr2.group.Pf'+key)
                    barrier=group('OptQihooHome')
                    if parts is not None:
                        phish=next(i for i,r in enumerate(rr) if any(t.startswith('rrfilter.phishing-active-') for t in r.get('rule_set',[])))
                        assert barrier<phish
                        barrier=phish
                    if use_ads:
                        assert barrier<group('AdsSafe')
                        barrier=group('AdsSafe')
                    assert barrier<group('YoutubeMusic')<group('Youtube')<group('Alphabet')
                    assert barrier<group('AppleUpdate')<group('GoogleRegistryTld')
                    assert group('Alphabet')<=group('GoogleRegistryTld')<group('DomainsCn')
            lua.globals().mock=lua.table_from(ui,recursive=True)
        for flags in ('00000000000','00111000111','00111000200'): extra_order(settings.decode(flags))
    else:
        extra_order=None
    if os.environ.get('MT_FILTERS'):
        # Apply the same checks on a complete optional release, then simulate
        # clock skew and TIF expiry without waiting or changing the host clock.
        source=Path(os.environ['MT_FILTERS'])
        x=json.loads((source/'index.json').read_bytes())
        filt=read('filters.lua')
        feed=lua.table_from(x['core'],recursive=True)
        life=x['groups']['balanced-combined']['validity']
        assert x['core']['canonical_tag']==json.loads((tmp/'layout.json').read_bytes())['canonical_tag']
        raw=(source/'index.json').read_bytes().decode()
        _,body,allparts,_=filt.bind(raw,feed)
        assert hashlib.sha256(body.encode()).hexdigest()[:16]==x['tag'][-16:]
        folder=tmp/'sidecar'; folder.mkdir()
        (folder/'index.json').write_bytes(raw.encode())
        for rec in pythonize(allparts):
            data=(source/'sing-box'/rec['name']).read_bytes()
            assert hashlib.sha256(data).hexdigest()==rec['digest'] and len(data)==rec['bytes']
            (folder/rec['name']).write_bytes(data)
        feed.feed_tag=feed.feed_tag[:-1]+('1' if feed.feed_tag[-1]=='0' else '0')
        expect_error(filt.bind,raw,feed)
        feed.feed_tag=x['core']['feed_tag']
        lua.execute('real_date=os.date;os.date=function() return test_utc end')
        filter_checks=0
        for t,status in [(life['source_utc'],'balanced'),(life['expires_utc'],'no_tif'),('1970-01-01T00:00:00Z','no_tif')]:
            lua.globals().test_utc=t
            parts,actual,_,_=filt.selected(folder.as_posix(),feed)
            assert status==actual and len(parts)>0
            prior,report,_,_=filt.selected(folder.as_posix(),feed,status!='balanced')
            assert report==('fresh_pending' if status=='balanced' else 'expired_pending')
            assert len(prior)+len(parts)==len(allparts)+2
            assert sum(bool(p.get('guard')) for p in pythonize(parts))==2
            assert all(('balanced-combined' in p['tag'])==(status=='balanced') for p in pythonize(parts) if not p.get('guard'))
            for bits in ('00101010111','11111110200'):
                options=settings.decode(bits)
                obj,stats=render(lua.table_from(native,recursive=True),cache,options,None,dns,parts)
                assert verify(obj,cache,options,parts)==stats.assets
                cfg=tmp/'filters.json'
                cfg.write_text(json.dumps(pythonize(obj)),encoding='utf-8')
                for core in cores.values():
                    subprocess.run([core,'check','-c',cfg],check=True,stdout=subprocess.DEVNULL)
                    filter_checks+=1
                expect_error(verify,obj,cache,settings.defaults)
                for section in ('route','dns'):
                    altered=pythonize(obj)
                    rules=[r for r in altered[section]['rules'] if r.get('type')=='logical'
                           and 'rrfilter.ad-guard-cn' in str(r)]
                    assert len(rules)==1 and rules[0]['mode']=='and'
                    rules[0]['rules'][1]['invert']=False
                    expect_error(verify,lua.table_from(altered,recursive=True),cache,options,parts)
        phish=x['groups']['phishing-active']
        validity=phish['validity']
        _,pbody,phishparts,_=filt.bind(raw,feed,'phishing')
        assert pbody==body and len(phishparts)==len(phish['shards'])>0
        for rec in pythonize(phishparts):
            data=(source/'sing-box'/rec['name']).read_bytes()
            assert rec['name'].startswith('phishing-active-')
            assert hashlib.sha256(data).hexdigest()==rec['digest'] and len(data)==rec['bytes']
            (folder/rec['name']).write_bytes(data)
        for field,value in [('source','other'),('count',phish['count']+1),
                            ('validity',dict(validity,expires_utc='2099-01-01T00:00:00Z')),
                            ('validity',dict(validity,on_expiry=['global-pro']))]:
            altered=json.loads(raw)
            altered['groups']['phishing-active'][field]=value
            expect_error(filt.bind,json.dumps(altered,separators=(',',':'),sort_keys=True),feed,'phishing')
        legacy=json.loads(raw)
        del legacy['groups']['phishing-active']
        legacy=json.dumps(legacy,separators=(',',':'),sort_keys=True)
        filt.bind(legacy,feed)
        expect_error(filt.bind,legacy,feed,'phishing')
        # Independent sources issue updates at different hours. Exercising only
        # the phishing start time can leave TIF on fallback in every joint test.
        windows = (life, validity)
        joint_start = max(w['source_utc'] for w in windows)
        joint_end = min(w['expires_utc'] for w in windows)
        checkpoints = {'1970-01-01T00:00:00Z'} | {
            w[k] for w in windows for k in ('source_utc', 'expires_utc')
        }
        joint_checks = profile_checks = 0
        for t in sorted(checkpoints):
            on = validity['source_utc'] <= t < validity['expires_utc']
            tif = life['source_utc'] <= t < life['expires_utc']
            lua.globals().test_utc=t
            ps,status,expires,count=filt.selected(folder.as_posix(),feed,None,'phishing')
            assert (len(ps)>0)==on and status==('active' if on else 'expired')
            assert expires==validity['expires_utc'] and count==phish['count']
            last,reported,_,_=filt.selected(folder.as_posix(),feed,not on,'phishing')
            assert bool(len(last))!=on and reported==('fresh_pending' if on else 'expired_pending')
            for combined in [False,True]:
                parts=filt.selected(folder.as_posix(),feed)[0] if combined else lua.table()
                if combined:
                    active = {row['tag'] for row in pythonize(parts) if not row.get('guard')}
                    profiles = ('balanced-combined',) if tif else ('global-pro', 'cn-app-lite')
                    assert active == {'rrfilter.' + part['id'] for name in profiles
                                      for part in x['groups'][name]['shards']}
                for i in range(1,len(ps)+1):
                    parts[len(parts)+1]=ps[i]
                options=settings.decode('00111011200' if combined else '00111001111')
                if extra_order and on and combined:
                    extra_order(options,parts)
                obj,stats=render(lua.table_from(native,recursive=True),cache,options,None,dns,parts)
                assert verify(obj,cache,options,parts)==stats.assets
                conf=pythonize(obj)
                for section,key,want in [('route','action','reject'),('dns','rcode','NXDOMAIN')]:
                    rules=conf[section]['rules']
                    signs=[(i,r.get(key)) for i,r in enumerate(rules)
                           if any(tag.startswith('rrfilter.phishing-active-') for tag in r.get('rule_set',[]))]
                    wx=next(i for i,r in enumerate(rules) if 'rr2.split.PfWechat.names' in r.get('rule_set',[]))
                    assert bool(signs)==on and all(i>wx and value==want for i,value in signs)
                    edu=next(i for i,r in enumerate(rules) if 'rr2.split.education-direct.names' in r.get('rule_set',[]))
                    assert wx<edu and all(i>edu for i,_ in signs)
                    def misplaced(early,late):
                        altered=pythonize(obj)
                        rows=altered[section]['rules']
                        rows.insert(early,rows.pop(late))
                        expect_error(verify,lua.table_from(altered,recursive=True),cache,options,parts)
                    misplaced(wx,edu)
                    if on and combined:
                        ad=next(i for i,r in enumerate(rules) if r.get('type')=='logical' and 'rrfilter.ad-guard-cn' in str(r))
                        assert signs[0][0]<ad
                        misplaced(signs[0][0],ad)
                if on:
                    options.phishing_active=False
                    expect_error(verify,obj,cache,options,parts)
                cfg.write_text(json.dumps(conf),encoding='utf-8')
                for core in cores.values():
                    subprocess.run([core,'check','-c',cfg],check=True,stdout=subprocess.DEVNULL)
                    profile_checks += 1
                    if on and combined and tif:
                        joint_checks += 1
                    if combined and t == (joint_start if joint_start < joint_end else validity['source_utc']):
                        assert on and (tif or joint_start >= joint_end)
                        probes+=check_dns(core,tmp,conf,pythonize(options))
                        route_probes+=check_routes(core,conf,pythonize(options))
        assert (joint_checks >= len(cores)) == (joint_start < joint_end)
        print('PASS', profile_checks, 'phishing checks across both freshness windows,',
              joint_checks, 'with active TIF + phishing, including standalone, expiry and clock skew')
        lua.execute('os.date=real_date')
        assert filter_checks==6*len(cores)
        print('PASS',filter_checks,'filter checks on',len(cores),'real cores with active, expired and not-yet-valid TIF')
    # Cover all 32 unrelated switch configurations in both endpoint extremes.
    # Exercise the other ten DNS combinations with the common LAN settings.
    scenarios=[f'{i:05b}000'+mode for i in range(32) for mode in ('000','111')]
    scenarios.extend('00111000'+mode for mode in modes if mode not in ('000','111'))
    # Also exercise the exact clean-install profile with optional app ads off.
    scenarios.append(default)
    for i,bits in enumerate(scenarios):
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
            if bits.startswith('00111000') or bits in (default,'00000000000','10111000111'):
                probes+=check_dns(core,tmp,res,pythonize(options))
            if bits.startswith('00111000') or bits in (default,'00000000000','10111000111','11111000111'):
                route_probes+=check_routes(core,res,pythonize(options))
        if bits=='10111000111':
            for count,changed in enumerate(altered_configs(res),1):
                expect_error(verify,lua.table_from(changed,recursive=True),cache,options)
            print('PASS',count,'invalid DNS, STUN and UDP 443 configurations rejected')
        if i==0:
            if mapping:
                for key in ['geosite-google','geoip-google']:
                    iref,ref=next((idx,item) for idx,item in enumerate(res['route']['rule_set']) if item['tag']==key)
                    assert ref['path']==cache+'/objects/'+mapping[key]
                    obj.route.rule_set[iref+1].path='/tmp/etc/passwall2_tmp/singbox_srss/'+key+'.srs'
                    expect_error(verify,obj,cache,options)
                    obj.route.rule_set[iref+1].path=ref['path']
                broken=lua.table_from(native,recursive=True)
                broken.route.rule_set[1].path='/tmp/etc/passwall2_tmp/singbox_srss/geosite-unknown.srs'
                expect_error(render,broken,cache,options,None,dns)
            obj.dns.final='direct'
            expect_error(verify,obj,cache,options)
    assert checks==len(scenarios)*len(cores)
    print('PASS',checks,'real core checks, 12 DNS combinations plus switch matrix on',
          ', '.join(cores), 'with',stats.assets,'native sets')
    print('PASS',probes,'isolated router DNS queries, including outage, retry, NXDOMAIN and separate video detour')
    print('PASS',route_probes,'loopback HTTP, TLS, STUN and UDP first-match checks with isolated outbounds')
