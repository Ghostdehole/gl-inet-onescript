"""Replay public, pinned SRS and Xray updates in a disposable shell tree, never on a device."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys


def run_lua():
    from lupa.lua51 import LuaRuntime, lua_type
    def obj(t):
        if lua_type(t)!='table':
            return t
        return [obj(t[i+1]) for i in range(len(t))] if len(t) else {k:obj(v) for k,v in t.items()}
    lua=LuaRuntime()
    sys.stdout.reconfigure(newline='\n')
    lua.globals().emit=print
    lua.execute('print=function(...) emit(...) end')
    lua.globals().arg=lua.table_from(sys.argv[2:])
    lua.globals().parse=lambda s:lua.table_from(json.loads(s),recursive=True)
    lua.globals().stringify=lambda t:json.dumps(obj(t))
    lua.execute('package.loaded["luci.jsonc"]={parse=parse,stringify=stringify}')
    if sys.argv[1]=='-':
        lua.execute(sys.stdin.read())
    else:
        lua.eval('dofile')(sys.argv[1])


if __name__=='__main__':
    run_lua()


def storage(tmp, engine, sb, xr, mf, pack, receipt, dat, fetch, base, feed, pins):
    root=tmp/'storage'
    root.mkdir()
    shell=r'C:\Program Files\Git\bin\bash.exe' if os.name=='nt' else '/bin/bash'
    posix=subprocess.check_output([shell,'-c','pwd'],cwd=root,text=True).strip()
    assert ' ' not in posix
    state=root/'state'
    key=hashlib.sha256(receipt.encode()).hexdigest()
    active=state/'releases'/key
    slot=active/'slot-a'
    slot.mkdir(parents=True)
    (active/'release').write_bytes(receipt.encode())
    (active/'active-slot').write_bytes(b'a\n')
    assert set(pins)=={'index.json','SHA256SUMS'}
    for name, sha in pins.items():
        if 'MT_CORE_HOME' in os.environ:
            d=Path(os.environ['MT_CORE_HOME'])
            shutil.copyfile(d/('export/clients/index.json' if name=='index.json' else 'export/data/SHA256SUMS'),slot/name)
            assert hashlib.sha256((slot/name).read_bytes()).hexdigest()==sha
        else:
            url='https://raw.githubusercontent.com/Ghostdehole/routing-rules/'+feed if name=='index.json' else base
            fetch(url+'/'+('feed-SHA256SUMS' if name=='SHA256SUMS' else name),slot/name,sha)
    shutil.copyfile(pack,slot/'router.tar.gz')
    shutil.copyfile(mf,slot/'router-manifest.json')
    shutil.copytree(os.environ['MT_FILTERS'], root/'remote')
    for name in ('geosite.dat','geoip.dat'):
        shutil.copyfile(dat/name,root/'remote'/name)
    (root/'ram').mkdir()
    (root/'bin').mkdir()
    def script(path,txt):
        f=root/path
        f.write_text(txt,encoding='utf8',newline='\n')
        f.chmod(0o700)
    for name in ('bundle.lua','filters.lua','filters.sh','pack.sh','prune.sh','xray.sh'):
        s=(engine/name).read_text('utf8')
        if name=='pack.sh':
            s=s.replace('2>/dev/null || return 1','|| return 1')
        s=re.sub(r'(?<![\w./])/tmp(?=/|[ \n])',lambda _:posix+'/ram',s)
        s=s.replace('/usr/share/routing-rules',posix+'/state').replace('/usr/bin/sing-box','"$SB"').replace('/usr/bin/xray','"$XR"')
        script(name,s)
    script('bin/lua','#!/bin/sh\nexec "$PY" -B "$SUITE" "$@"\n')
    script('bin/sync','#!/bin/sh\nexit 0\n')
    if os.name=='nt':
        # Git for Windows lacks flock. This fixture owns a single-use cache.
        # Linux CI still acquires the actual file lock.
        script('bin/flock','#!/bin/sh\ntest "$*" = "-w 45 7"\n')
    script('bin/curl',r'''#!/bin/sh
set -eu
while [ "$1" != -o ];do shift;done
echo "$3" >>"$ROOT/downloads"
case "$3" in
    */"$FEED"/index.json) cp "$ROOT/state/current/slot-a/index.json" "$2"; exit;;
    */feed-SHA256SUMS) cp "$ROOT/state/current/slot-a/SHA256SUMS" "$2"; exit;;
    */router-manifest.json|*/router.tar.gz) cp "$ROOT/state/current/slot-a/${3##*/}" "$2"; exit;;
    */index.json) file=index.json;;
    */sing-box/*.srs) file=sing-box/${3##*/};;
    *) exit 42;;
esac
cp "$ROOT/remote/$file" "$2"
''')
    env=dict(os.environ,MSYS='winsymlinks:sys',PY=Path(sys.executable).as_posix(),FEED=feed,
             ROOT=posix,SUITE=Path(__file__).resolve().as_posix(),SB=sb.as_posix(),XR=xr.as_posix())
    def run(code,ok=True):
        x=subprocess.run([shell,'-ec','export PATH="$ROOT/bin:$PATH"\n'+code],env=env,cwd=root,
                         text=True,encoding='utf8',errors='replace',capture_output=True,timeout=210)
        assert (x.returncode==0)==ok,(code,x.returncode,x.stdout,x.stderr[-1600:])
        return x.stdout.strip()
    # Git Bash's emulated symlink is not readable by Windows C libraries.
    if os.name=='nt':
        shutil.copytree(active,state/'current')
    else:
        run('cd state && ln -s releases/'+key+' current')
    # No network in this tree. Use actual published bytes for both indexes,
    # the receipt, the compressed SRS bundle and the optional filter shards.
    publication=tmp/'release.json'
    if not publication.exists():
        publication=pack.with_name('release.json')
    raw=publication.read_bytes()
    data=json.loads(raw)
    tag=data['refs']['canonical']
    assert tag==receipt.splitlines()[0] and feed==data['refs']['feed']
    assets=[dict(name=name,state='uploaded',browser_download_url=base+'/'+name,
                 digest='sha256:'+sha,size=len(raw) if name=='release.json' else 10)
            for name,sha in {**data['sha256'],'release.json':hashlib.sha256(raw).hexdigest()}.items()]
    publication_info=dict(tag_name=tag,draft=False,prerelease=False,assets=assets,
                          target_commitish=data['refs']['commit'])
    (root/'gh.json').write_text(json.dumps(publication_info))
    (root/'release.json').write_bytes(raw)
    cmd='lua bundle.lua receipt gh.json '+tag
    assert run(cmd)==hashlib.sha256(raw).hexdigest()+' '+str(len(raw))
    run(cmd+' release.json > pins')
    for target in ('0'*40,'main','A'*40,None):
        (root/'gh.json').write_text(json.dumps({**publication_info,'target_commitish':target}))
        run(cmd+' release.json',False)
    (root/'gh.json').write_text(json.dumps(publication_info))
    (root/'changed').write_text(json.dumps({**data,'refs':{**data['refs'],'commit':'0'*40}}))
    run(cmd+' changed',False)
    sealed=(root/'pins').read_text().strip().split()
    assert sealed==[feed,pins['index.json'],data['refs']['extensions'],
                    data['refs']['extensions_index_sha256'],pins['SHA256SUMS'],
                    data['sha256']['router-manifest.json'], data['sha256']['router.tar.gz']]
    for ref,value in [('feed','../untrusted'),('extensions','extensions-other'),
                      ('extensions_index_sha256','a'*64),('canonical','old')]:
        (root/'changed').write_text(json.dumps({**data,'refs':{**data['refs'],ref:value}}))
        run(cmd+' changed',False)
    (root/'changed').write_text(json.dumps({**data,'sha256':{**data['sha256'],'router.tar.gz':'1'*64}}))
    run(cmd+' changed',False)
    fetch_cmd='./pack.sh fetch state/current/release "$ROOT/ram/new" state/current/slot-a pins'
    run(fetch_cmd)
    assert (root/'ram/new/index.json').read_bytes()==(slot/'index.json').read_bytes()
    assert '/'+feed+'/index.json' in (root/'downloads').read_text()
    assert '/feeds/index.json' not in (root/'downloads').read_text()
    (root/'wrong').write_text(' '.join([feed,'f'*64,*sealed[2:]])+'\n',newline='\n')
    run(fetch_cmd.replace('/ram/new','/ram/bad').replace('slot-a pins','slot-a wrong'),False)
    assert not (root/'ram/bad/index.json').exists()
    for i, bad in [(0,'feeds-other'), (3,'x'*64), (4,'a'*63), (5,'1'*64), (6,'2'*64)]:
        wrong=sealed.copy()
        wrong[i]=bad
        (root/'wrong').write_text(' '.join(wrong)+'\n',newline='\n')
        run(fetch_cmd.replace('/ram/new','/ram/rejected-'+str(i)).replace('slot-a pins','slot-a wrong'),False)
        assert not (root/'ram'/('rejected-'+str(i))/'router-manifest.json').exists()
    for profile in ('filters','phishing'):
        run('./pack.sh '+profile+'-check state/current/release state/current/slot-a pins')
    assert '/'+sealed[2]+'/index.json' in (root/'downloads').read_text()
    assert '/extensions/index.json' not in (root/'downloads').read_text()
    def filt(mode,ok=True):
        return run('./pack.sh filters-'+mode+' state/current/release state/current/slot-a',ok)
    installed=state/'filters'/feed
    assert filt('local')=='absent'
    filt('check')
    assert not installed.exists()
    # The previous four-file format still boots. A newly staged slot keeps
    # the pins for the later, independent LuCI enable operation.
    inspect='./pack.sh list state/current/release state/current/slot-a'
    assert run(inspect)==sealed[-1]
    stored_pins=state/'current/slot-a/pins'
    stored_pins.write_text(' '.join([*sealed[:-1],'0'*64])+'\n',newline='\n')
    run(inspect,False)
    shutil.copyfile(root/'pins',stored_pins)
    assert run(inspect)==sealed[-1]
    (root/'downloads').write_bytes(b'')
    sample=next((root/'remote'/'sing-box').glob('balanced-combined-*.srs'))
    raw=sample.read_bytes()
    sample.write_bytes(b'SRS-invalid')
    filt('prepare',False)
    assert not installed.exists()
    sample.write_bytes(raw)
    filt('prepare')
    (root/'wrong').write_text(' '.join([*sealed[:3],'e'*64,*sealed[4:]])+'\n',newline='\n')
    run('./pack.sh filters-check state/current/release state/current/slot-a wrong',False)
    assert filt('local')==posix+'/state/filters/'+feed
    groups=json.loads((installed/'index.json').read_bytes())['groups']
    assert len(list(installed.glob('*.srs')))==2+sum(len(groups[n]['shards']) for n in ('balanced-combined','global-pro','cn-app-lite'))
    assert {f.name for f in installed.glob('ad-guard*.srs')}=={'ad-guard-cn.srs','ad-guard-world.srs'}
    assert not list(installed.glob('phishing*'))
    anti=state/'phishing'/feed
    def phish(mode,ok=True):
        return run('./pack.sh phishing-'+mode+' state/current/release state/current/slot-a',ok)
    assert phish('local')=='absent'
    phish('check')
    assert not anti.exists()
    candidate=next((root/'remote'/'sing-box').glob('phishing-active-*.srs'))
    original=candidate.read_bytes()
    candidate.write_bytes(b'SRS-corrupt')
    phish('prepare',False)
    assert not anti.exists() and filt('local')==posix+'/state/filters/'+feed
    candidate.write_bytes(original)
    phish('prepare')
    download_log=(root/'downloads').read_text()
    assert '/extensions/index.json' not in download_log
    assert download_log.count('/'+sealed[2]+'/index.json')>=2
    assert phish('local')==posix+'/state/phishing/'+feed
    assert {p.name for p in anti.glob('*.srs')}=={p['id']+'.srs' for p in groups['phishing-active']['shards']}
    chosen=anti/candidate.name
    chosen.write_bytes(b'SRS-corrupt')
    phish('local',False)
    chosen.write_bytes(original)
    phish_retire='./pack.sh phishing-retire state/current/release "$ROOT/state/phishing/'+feed+'"'
    run(phish_retire)
    assert anti.exists()
    (installed/'unowned').write_bytes(b'keep')
    retire='./pack.sh filters-retire state/current/release "$ROOT/state/filters/'+feed+'"'
    run(retire,False)
    assert (installed/'unowned').read_bytes()==b'keep'
    (installed/'unowned').unlink()
    run(retire)
    assert installed.exists()
    # Only records created by this transaction are swept on a failed
    # preflight. Protect current, previous, live ACLs and unowned files.
    claims=[state/profile/('.pending-'+feed) for profile in ('filters','phishing')]
    records=[claim.read_bytes() for claim in claims]
    def retry_cleanup(ok=True):
        for claim,body in zip(claims,records):
            claim.write_bytes(body)
        run('./prune.sh pending',ok)
    retry_cleanup()
    assert installed.exists() and anti.exists() and not any(f.exists() for f in claims)
    run('mv state/current/slot-a state/current/retired')
    run('mkdir state/previous; mv state/current/retired state/previous/slot-b')
    retry_cleanup()
    assert installed.exists() and anti.exists()
    run('mv state/previous/slot-b state/current/retired')
    acl=root/'ram/etc/passwall2/acl/acl_default.json'
    acl.parent.mkdir(parents=True,exist_ok=True)
    acl.write_text(json.dumps({'path':str(installed)}))
    retry_cleanup()
    assert installed.exists() and anti.exists()
    acl.unlink()
    part=state/'filters'/records[0].decode().splitlines()[0].split()[2]
    part.mkdir()
    shutil.copyfile(installed/'feed.json',part/'feed.json')
    (installed/'unowned').write_bytes(b'keep')
    retry_cleanup(False)
    assert not part.exists() and (installed/'unowned').read_bytes()==b'keep'
    assert claims[0].is_file() and not anti.exists() and not claims[1].exists()
    (installed/'unowned').unlink()
    run('./prune.sh pending')
    assert not installed.exists() and not any(f.exists() for f in claims)
    run('mv state/current/retired state/current/slot-a')
    print('PASS isolated balanced and phishing storage, dry run, damaged shards, unknown files, active protection and retirement')
    script('prepare',r'''#!/bin/sh
set -eu
rrdir=$ROOT
base=$ROOT/state
old_pointer=releases/$(sha256sum "$base/current/release" | cut -c1-64)
work=$ROOT/ram
mkdir -p "$work/files"
valid_pointer(){ test "$(sha256sum "$base/$1/release" | cut -c1-64)" = "${1#*/}"; }
err(){ echo "$*" >&2;exit 1; }
regular_file(){ [ -f "$1" ] && [ ! -L "$1" ]; }
valid_download(){ regular_file "$1" && [ "$(sha256sum "$1"|cut -c1-64)" = "$2" ] && [ "$(wc -c <"$1")" -eq "$3" ]; }
download(){ cp "$ROOT/remote/${1##*/}" "$2"; }
switch_link(){ ln -s "$1" "$base/link" && mv -Tf "$base/link" "$2"; }
. "$rrdir/xray.sh"
rr_xray_prepare
''')
    ip=root/'remote'/'geoip.dat'
    ip.write_bytes(b'short')
    run('./prepare',False)
    assert not (state/'xray'/'current').exists()
    shutil.copyfile(dat/ip.name,ip)
    run('./prepare')
    assert run('readlink state/xray/current')==key
    assert not list(active.glob('*.dat'))
    assert len(list((state/'xray'/key).glob('*.dat')))==2
    run('./prepare')
    print('PASS shell Xray pair check and atomic publication, damaged DAT refusal, reuse, SRS directory remains DAT-free')
