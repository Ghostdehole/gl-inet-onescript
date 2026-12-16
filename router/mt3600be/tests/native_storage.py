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
    for name in ('bundle.lua','filters.lua','filters.sh','pack.sh','xray.sh'):
        s=(engine/name).read_text('utf8')
        if name=='pack.sh':
            s=s.replace('2>/dev/null || return 1','|| return 1')
        s=re.sub(r'(?<![\w./])/tmp(?=/|[ \n])',lambda _:posix+'/ram',s)
        s=s.replace('/usr/share/routing-rules',posix+'/state').replace('/usr/bin/sing-box','"$SB"').replace('/usr/bin/xray','"$XR"')
        script(name,s)
    script('bin/lua','#!/bin/sh\nexec "$PY" -B "$SUITE" "$@"\n')
    script('bin/curl',r'''#!/bin/sh
set -eu
while [ "$1" != -o ];do shift;done
case "$3" in
    */index.json) file=index.json;;
    */sing-box/*.srs) file=sing-box/${3##*/};;
    *) exit 42;;
esac
cp "$ROOT/remote/$file" "$2"
''')
    env=dict(os.environ,MSYS='winsymlinks:sys',PY=Path(sys.executable).as_posix(),
             ROOT=posix,SUITE=Path(__file__).resolve().as_posix(),SB=sb.as_posix(),XR=xr.as_posix())
    def run(code,ok=True):
        x=subprocess.run([shell,'-ec','export PATH="$ROOT/bin:$PATH"\n'+code],env=env,cwd=root,
                         text=True,capture_output=True,timeout=210)
        assert (x.returncode==0)==ok,(code,x.returncode,x.stdout,x.stderr[-1600:])
        return x.stdout.strip()
    # Git Bash's emulated symlink is not readable by Windows C libraries.
    if os.name=='nt':
        shutil.copytree(active,state/'current')
    else:
        run('cd state && ln -s releases/'+key+' current')
    def filt(mode,ok=True):
        return run('./pack.sh filters-'+mode+' state/current/release state/current/slot-a',ok)
    installed=state/'filters'/feed
    assert filt('local')=='absent'
    filt('check')
    assert not installed.exists()
    sample=next((root/'remote'/'sing-box').glob('balanced-combined-*.srs'))
    raw=sample.read_bytes()
    sample.write_bytes(b'SRS-invalid')
    filt('prepare',False)
    assert not installed.exists()
    sample.write_bytes(raw)
    filt('prepare')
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
    run('mv state/current/slot-a state/current/retired')
    run(retire)
    assert not installed.exists() and anti.exists()
    run(phish_retire)
    assert not anti.exists()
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
