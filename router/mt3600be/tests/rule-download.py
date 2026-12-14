"""Run the shipped scheduler/updater against disposable paths and failing DNS/asset fixtures."""
import hashlib, os, re, subprocess, tempfile
from pathlib import Path

here = Path(__file__).resolve().parent
sources = here.parent/'personal/rules'
bash = r'C:\Program Files\Git\bin\bash.exe' if os.name == 'nt' else '/bin/bash'
with tempfile.TemporaryDirectory() as instance:
    root = Path(instance)
    path = subprocess.check_output([bash,'-c','pwd'],cwd=root,text=True).strip()
    fs = root/'fs'
    def write(name, data):
        file=root/name
        file.parent.mkdir(parents=True,exist_ok=True)
        file.write_text(data,encoding='utf8',newline='\n')
        return file
    def run(cmd, mode='unreachable', good=True, **env):
        out=subprocess.run([bash,'-c',cmd],cwd=root,env=dict(os.environ,MSYS='winsymlinks:sys',FIX=path,MODE=mode,**env),capture_output=True,text=True)
        assert (out.returncode==0)==good,(out.returncode,out.stdout,out.stderr)
        return out
    def localize(name):
        original=(sources/name).read_text('utf8')
        return re.sub(r'(?<![\w./])/(?:tmp|etc|www|var|usr/share|usr/libexec)(?=/|\b)',lambda m:path+'/fs'+m[0],original)
    write('fs/usr/libexec/routing-rules/update-release.sh',localize('update-release.sh'))
    write('fs/usr/libexec/routing-rules/check-scheduled.sh',localize('check-scheduled.sh'))
    write('fs/usr/libexec/routing-rules/release-helper.lua','fixture')
    # These minimal synthetic releases exercise the old seven-file path;
    # test the paired V2 transaction separately with a real, pinned archive.
    write('fs/usr/libexec/routing-rules/v2/transaction.sh','''rrdir="$scriptdir/v2"
rr_guard=0
rr_dirty=0
rr_preflight(){ :; }
rr_stage(){ :; }
rr_switch(){ :; }
rr_unswitch(){ :; }
''')
    write('fs/usr/libexec/routing-rules/v2/state.sh','#!/bin/sh\ntest "$1" = integrity && test ! -e "$FIX/detached"\n').chmod(0o755)
    for tool in ('gate','prune'):
        write('fs/usr/libexec/routing-rules/v2/'+tool+'.sh','#!/bin/sh\nexit 0\n').chmod(0o755)
    rules=fs/'usr/share/routing-rules'
    def manifest(tag, asset):
        return f'{tag}\n{hashlib.sha256(asset).hexdigest()} {len(asset)} geosite.dat\n'
    prior=b'previous-good'
    meta=manifest('prior',prior).encode()
    current='releases/'+hashlib.sha256(meta).hexdigest()
    stored=rules/current
    stored.mkdir(parents=True)
    (stored/'release').write_bytes(meta)
    (stored/'geosite.dat').write_bytes(prior)
    (stored/'catalog-v1.json').write_bytes(b'["previous"]')
    write('fs/tmp/sysinfo/board_name','glinet,gl-mt3600be\n')
    write('fs/etc/config/passwall2','existing service preferences')
    write('fs/tmp/etc/passwall2/acl/acl_default.json','existing runtime')
    write('fs/tmp/etc/passwall2/nodesocks_default_fixture.json','{"inbounds":[]}')
    write('fs/tmp/etc/passwall2_tmp/singbox_srss/geosite-cn.srs','SRS-current')
    ui='fs/www/luci-static/resources/pw2-platform';(root/ui).mkdir(parents=True)
    run(f'cd fs/usr/share/routing-rules && ln -s {current} current && cd "$FIX" && ln -s "$FIX/fs/usr/share/routing-rules/current/catalog-v1.json" {ui}/catalog-v1.json')
    write('bin/uci','''#!/bin/sh
case "$*" in
  *v2ray_location_asset) printf '%s\\n' "$FIX/fs/usr/share/routing-rules/current";;
  *global_app*sing_box_file) echo "$FIX/fs/usr/libexec/routing-rules/v2/launch.sh";;
  *active.type) echo sing-box;;
  *global*enabled) echo 1;; *global*node) echo active;; *active.protocol) echo _shunt;; *active.shunt_group) echo CN;; esac
''')
    write('bin/flock','#!/bin/sh\nexit 0\n')
    write('bin/logger','#!/bin/sh\nprintf "%s\\n" "$*" >> "$FIX/scheduler-log"\n')
    write('previous-manifest',meta.decode())
    write('new-manifest',manifest('new',b'newgood'))
    write('bin/ucode','''#!/bin/sh
case "$2" in *'rows=[]'*) printf '["previous"]';; *'rows=json'*) exit 0;; *) echo 57575;; esac
''')
    write('bin/lua','''#!/bin/sh
case "$2" in
  cache-list) exit 0;;
  manifest) case "$(cat "$3")" in prior|new) if [ "$(cat "$3")" = prior ]; then cat "$FIX/previous-manifest"; else cat "$FIX/new-manifest"; fi;; *) exit 9;; esac;;
  catalog) test "$(cat "$3/geosite.dat")" = newgood && touch "$FIX/validated-new-asset"; exit 17;;
  *) exit 18;; esac
''')
    write('bin/curl','''#!/bin/sh
test "$1" = -q || exit 81
route=direct
case "$*" in *'--proxy socks5h://127.0.0.1:57575'*) route=proxy;; *'--proxy '*) exit 82;; esac
while [ "$1" != -o ]; do
  case "$1" in
    --connect-timeout) connect=$2;; --max-time) total=$2;;
    --speed-limit) speed=$2;; --speed-time) stall=$2;; --max-filesize) size=$2;;
  esac
  shift
done
case "$3" in https://api.github.com/repos/Ghostdehole/routing-rules/releases/latest) kind=meta;; https://github.com/Ghostdehole/routing-rules/releases/download/new/geosite.dat) kind=asset;; *) exit 83;; esac
echo "$route-$kind" >> "$FIX/network-log"
echo "$route-$kind $connect $total $speed $stall $size" >> "$FIX/timeout-log"
case "$MODE:$route:$kind" in
  both-down:*|proxy-only:direct:*) exit 28;;
  invalid-manifest:direct:meta) printf garbage;;
  bad-digest:*:meta|good-proxy-asset:*:meta|stored:*:meta) printf new;;
  bad-digest:*:asset|good-proxy-asset:direct:asset) printf corrupt;;
  good-proxy-asset:proxy:asset) printf newgood;;
  *:*:meta) printf prior;; *) exit 84;; esac > "$2"
''')
    write('fs/etc/init.d/passwall2','#!/bin/sh\necho unexpected-service-reload >> "$FIX/reloads"\n')
    run('chmod +x bin/* fs/etc/init.d/passwall2; test -L fs/usr/share/routing-rules/current')
    def snapshot():
        command='readlink fs/usr/share/routing-rules/current; sha256sum fs/etc/config/passwall2 fs/tmp/etc/passwall2/acl/acl_default.json fs/tmp/etc/passwall2_tmp/singbox_srss/geosite-cn.srs fs/usr/share/routing-rules/current/geosite.dat fs/www/luci-static/resources/pw2-platform/catalog-v1.json'
        return run(command).stdout
    before=snapshot()
    write('detached','1')
    run('export PATH="$FIX/bin:$PATH"; sh fs/usr/libexec/routing-rules/check-scheduled.sh')
    assert not (root/'network-log').exists() and 'Deferred' in (root/'scheduler-log').read_text()
    (root/'detached').unlink()
    for mode,good,calls in [
        ('direct-up',True,'direct-meta'),
        ('proxy-only',True,'direct-meta proxy-meta'),
        ('invalid-manifest',True,'direct-meta proxy-meta'),
        ('both-down',False,'direct-meta proxy-meta'),
        ('bad-digest',False,'direct-meta direct-asset proxy-asset'),
        ('good-proxy-asset',False,'direct-meta direct-asset proxy-asset'),
        ('recovered',True,'direct-meta')]:
        write('network-log',''); write('scheduler-log','')
        run('export PATH="$FIX/bin:$PATH"; sh fs/usr/libexec/routing-rules/check-scheduled.sh',mode,good)
        assert (root/'network-log').read_text().splitlines()==calls.split(),mode
        assert ('succeeded' if good else 'failed') in (root/'scheduler-log').read_text()
        # The fixture deliberately stops at the catalogue validator after accepting new bytes.
        if mode=='good-proxy-asset': assert (root/'validated-new-asset').is_file()
        elif mode=='bad-digest': assert not (root/'validated-new-asset').exists()
        assert not (root/'reloads').exists() and snapshot()==before
    # A large asset that continues at 16 KiB/s gets time to finish. Both routes
    # use the same cap, stall cutoff and metadata budget.
    for size,seconds in [(7,60),(23_280_817,1451),(99_999_999,1800)]:
        new_sum=hashlib.sha256(b'newgood').hexdigest()
        write('new-manifest',f'new\n{new_sum} {size} geosite.dat\n')
        write('timeout-log','')
        run('export PATH="$FIX/bin:$PATH"; sh fs/usr/libexec/routing-rules/update-release.sh update','bad-digest',False)
        assert (root/'timeout-log').read_text().splitlines()==[
            'direct-meta 12 45 1024 30 1048576',f'direct-asset 12 {seconds} 1024 30 {size}',
            f'proxy-asset 12 {seconds} 1024 30 {size}']
    # Returning to the latest version still fetches its current official
    # manifest. Only a regular, digest-verified file in the named snapshot
    # can replace downloading that particular asset.
    latest=manifest('new',b'newgood')
    write('new-manifest',latest)
    cached=rules/'releases'/hashlib.sha256(latest.encode()).hexdigest()
    cached.mkdir()
    (cached/'release').write_text(latest,encoding='utf8',newline='\n')
    (cached/'geosite.dat').write_bytes(b'newgood')
    write('fs/usr/share/routing-rules/paused','')
    def resume(source_ok):
        write('network-log','')
        (root/'validated-new-asset').unlink(missing_ok=True)
        # The simulated catalogue deliberately stops the transaction after staging.
        run('export PATH="$FIX/bin:$PATH"; sh fs/usr/libexec/routing-rules/update-release.sh resume','stored',False)
        expected=['direct-meta'] if source_ok else ['direct-meta','direct-asset','proxy-asset']
        assert (root/'network-log').read_text().splitlines()==expected
        assert (root/'validated-new-asset').exists()==source_ok and snapshot()==before
    resume(True)
    (cached/'release').write_bytes(b'wrong manifest')
    resume(False)
    (cached/'release').unlink()
    run(f'ln -s "$FIX/new-manifest" "{cached.relative_to(root).as_posix()}/release"')
    resume(False)
    run(f'rm "{cached.relative_to(root).as_posix()}/release"')
    (cached/'release').write_text(latest,encoding='utf8',newline='\n')
    (cached/'geosite.dat').write_bytes(b'corrupt')
    resume(False)
    (cached/'geosite.dat').unlink()
    write('external-asset','newgood')
    run(f'ln -s "$FIX/external-asset" "{cached.relative_to(root).as_posix()}/geosite.dat"')
    resume(False)
    print('PASS direct/proxy fallback, slow-link budgets, verified stored assets, corrupt/symlink rejection, retry and selection retention')
