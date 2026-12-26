"""Run the shipped scheduler/updater against disposable paths and failing DNS/asset fixtures."""
import hashlib, os, re, subprocess, tempfile
from datetime import datetime, timezone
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
        out=subprocess.run([bash,'-c',cmd],cwd=root,env=dict(os.environ,MSYS='winsymlinks:sys',FIX=path,MODE=mode,**env),
                           capture_output=True,text=True,encoding='utf8',errors='replace')
        assert (out.returncode==0)==good,(out.returncode,out.stdout,out.stderr)
        return out
    def localize(name):
        original=(sources/name).read_text('utf8')
        return re.sub(r'(?<![\w./])/(?:tmp|etc|www|var|usr/share|usr/libexec|usr/bin)(?=/|\b)',lambda m:path+'/fs'+m[0],original)
    write('fs/usr/libexec/routing-rules/update-release.sh',localize('update-release.sh'))
    write('fs/usr/libexec/routing-rules/engine/journal.sh',localize('engine/journal.sh'))
    write('fs/usr/libexec/routing-rules/check-scheduled.sh',localize('check-scheduled.sh'))
    write('fs/usr/libexec/routing-rules/release-helper.lua','fixture')
    # Include the DAT digests in metadata, never request the two large files.
    write('fs/usr/libexec/routing-rules/engine/transaction.sh','''rrdir="$scriptdir/engine"
rr_guard=0
rr_dirty=0
rr_preflight(){ rr_cache=; rr_source=; }
rr_stage(){ :; }
rr_switch(){ :; }
rr_unswitch(){ :; }
''')
    write('fs/usr/libexec/routing-rules/engine/state.sh','#!/bin/sh\ntest "$1" = integrity && test ! -e "$FIX/detached"\n').chmod(0o755)
    for tool in ('gate','prune'):
        write('fs/usr/libexec/routing-rules/engine/'+tool+'.sh','#!/bin/sh\nexit 0\n').chmod(0o755)
    rules=fs/'usr/share/routing-rules'
    common=['policy.json','cn-supplement.srs','education-direct.srs','ads.srs']
    def manifest(tag, asset, full=False, size=None):
        data={k:b'same' for k in common}
        data['catalog.json']=asset
        if full: data.update({'geosite.dat':b'large1','geoip.dat':b'large2'})
        return tag+'\n'+''.join(f'{hashlib.sha256(v).hexdigest()} {size if size and k=="catalog.json" else len(v)} {k}\n' for k,v in data.items())
    prior=b'previous-good'
    meta=manifest('prior',prior).encode()
    current='releases/'+hashlib.sha256(meta).hexdigest()
    stored=rules/current
    stored.mkdir(parents=True)
    (stored/'release').write_bytes(meta)
    for name in common: (stored/name).write_bytes(b'same')
    (stored/'catalog.json').write_bytes(prior)
    (stored/'services.json').write_bytes(b'["previous"]')
    write('fs/tmp/sysinfo/board_name','glinet,gl-mt3600be\n')
    write('fs/etc/config/passwall2','existing service preferences')
    write('fs/tmp/etc/passwall2/acl/acl_default.json','existing runtime')
    write('fs/tmp/etc/passwall2/nodesocks_default_fixture.json','{"inbounds":[]}')
    write('fs/tmp/etc/passwall2_tmp/singbox_srss/geosite-cn.srs','SRS-current')
    ui='fs/www/luci-static/resources/pw2-platform';(root/ui).mkdir(parents=True)
    run(f'cd fs/usr/share/routing-rules && ln -s {current} current && cd "$FIX" && ln -s "$FIX/fs/usr/share/routing-rules/current/services.json" {ui}/services.json')
    write('bin/uci','''#!/bin/sh
case "$*" in
  *v2ray_location_asset) printf '%s\\n' "$FIX/fs/usr/share/routing-rules/current";;
  *global_app*sing_box_file) echo "$FIX/fs/usr/libexec/routing-rules/engine/launch.sh";;
  *active.type) echo sing-box;;
  *global*enabled) echo 1;; *global*node) echo active;; *active.protocol) echo _shunt;; *active.shunt_group) echo CN;; esac
''')
    write('bin/flock','#!/bin/sh\nexit 0\n')
    write('bin/logger','#!/bin/sh\nprintf "%s\\n" "$*" >> "$FIX/scheduler-log"\n')
    write('previous-manifest',manifest('prior',prior,True))
    write('new-manifest',manifest('new',b'newgood',True))
    write('bin/ucode','''#!/bin/sh
case "$2" in *'rows=[]'*) printf '["previous"]';; *'rows=json'*) exit 0;; *) echo 57575;; esac
''')
    write('bin/lua','''#!/bin/sh
case "$2" in
  manifest)
    if [ "$MODE" = late ];then
        echo "$RR_RELEASE_AFTER $RR_RELEASE_BEFORE" >> "$FIX/cutoff"
        test -e "$FIX/delays" || exit 9
    fi
    case "$(cat "$3")" in prior|new) if [ "$(cat "$3")" = prior ]; then cat "$FIX/previous-manifest"; else cat "$FIX/new-manifest"; fi;; *) exit 9;; esac;;
  references) test ! -f "$FIX/reject-label" || exit 54; echo geosite-cn;;
  ads) test "$5" = present && test -s "$6/ads.srs" && test "$3" != "$FIX/fs/etc/config" && cmp -s "$FIX/fs/etc/config/passwall2" "$3/passwall2" || exit 52;;
  catalog) test "$(cat "$3/catalog.json")" = newgood && touch "$FIX/validated-new-asset"; exit 17;;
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
case "$3" in https://api.github.com/repos/Ghostdehole/routing-rules/releases/latest) kind=meta;; https://github.com/Ghostdehole/routing-rules/releases/download/new/catalog.json) kind=asset;; *) echo unexpected >>"$FIX/network-log"; exit 83;; esac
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
        command='readlink fs/usr/share/routing-rules/current; sha256sum fs/etc/config/passwall2 fs/tmp/etc/passwall2/acl/acl_default.json fs/tmp/etc/passwall2_tmp/singbox_srss/geosite-cn.srs fs/usr/share/routing-rules/current/catalog.json fs/www/luci-static/resources/pw2-platform/services.json'
        return run(command).stdout
    before=snapshot()
    write('detached','1')
    run('export PATH="$FIX/bin:$PATH"; sh fs/usr/libexec/routing-rules/check-scheduled.sh')
    assert not (root/'network-log').exists() and 'Deferred' in (root/'scheduler-log').read_text()
    (root/'detached').unlink()
    # Migrate only the shipped default, never a user-defined job or another service.
    task='fs/usr/libexec/routing-rules/check-scheduled.sh'
    script='fs/usr/libexec/routing-rules/engine/schedule.sh'
    write(script,localize('engine/schedule.sh'))
    write('fs/etc/init.d/cron','#!/bin/sh\necho "$*" >> "$FIX/cron-log"\n').chmod(0o755)
    (fs/'etc/mt3600be-routing').mkdir(exist_ok=True,parents=True)
    entry=path+'/'+task
    prior_job='47 10,22 * * * '+entry+'\n'
    once_job='0 14 * * * '+entry+' daily\n'
    daily_job='0 * * * * '+entry+' daily\n'
    custom_job='1 11 * * * '+entry+'\n'
    cron=write('fs/etc/crontabs/root','15 8 * * * unrelated\n'+prior_job+prior_job+once_job)
    enable='export PATH="$FIX/bin:$PATH"; sh '+script+' enable'
    run(enable)
    run(enable)
    assert cron.read_text()=='15 8 * * * unrelated\n'+daily_job
    assert (root/'cron-log').read_text().splitlines()==['reload']
    write('fs/etc/crontabs/root',custom_job)
    run(enable)
    assert cron.read_text()==custom_job
    assert (root/'cron-log').read_text().splitlines()==['reload']
    write('bin/sleep','#!/bin/sh\necho "$1" >> "$FIX/delays"\n').chmod(0o755)
    write('bin/date','#!/bin/sh\nif [ "$1" = +%s ];then cat "$FIX/epoch";else exec /usr/bin/date "$@";fi\n').chmod(0o755)
    write('bin/pidof','#!/bin/sh\ntest "$1" = sing-box\n').chmod(0o755)
    write('bin/ip','#!/bin/sh\necho "default via 192.0.2.1"\n').chmod(0o755)
    epoch=int(datetime(2027,1,1,6,tzinfo=timezone.utc).timestamp())
    checkpoint=rules/'daily-state'
    write('epoch',str(epoch))
    call_daily='export PATH="$FIX/bin:$PATH"; sh '+task+' daily'
    call_boot='export PATH="$FIX/bin:$PATH"; sh '+task+' boot'
    run(call_boot)
    assert not (root/'network-log').exists()
    write('fs/etc/crontabs/root',daily_job)
    for mode,ok,delays in [('late',True,['900']),('both-down',False,['900','900']),
                           ('direct-up',True,[])]:
        checkpoint.unlink(missing_ok=True)
        (root/'delays').unlink(missing_ok=True)
        write('network-log','')
        run(call_daily,mode,ok)
        assert ((root/'delays').read_text().splitlines() if (root/'delays').exists() else [])==delays
        if mode=='both-down':
            assert (root/'network-log').read_text().splitlines()==['direct-meta','proxy-meta']*3
            assert not checkpoint.exists()
            write('epoch',str(epoch+3600))
        assert snapshot()==before and not (root/'reloads').exists()
    cutoffs=(root/'cutoff').read_text().splitlines()
    start='2026-12-31T22:53:00Z'
    assert cutoffs==[start+' 2027-01-01T22:53:00Z']*3
    assert checkpoint.read_text().strip()==start+' '+current
    write('network-log','')
    run(call_daily)
    run(call_boot)
    assert (root/'network-log').read_text()==''
    # An upgrade on a day that already succeeded must not force a download.
    checkpoint.write_text('2027-01-01T05:30:00Z '+current+'\n')
    run(call_daily)
    run(call_boot)
    assert (root/'network-log').read_text()==''
    checkpoint.unlink()
    write('epoch',str(epoch-1))
    run(call_boot,'direct-up')
    assert checkpoint.read_text().strip()=='2026-12-30T22:53:00Z '+current
    assert (root/'network-log').read_text().splitlines()==['direct-meta']
    write('epoch',str(epoch))
    run(call_daily,'direct-up')
    assert (root/'network-log').read_text().splitlines()==['direct-meta']*2
    assert checkpoint.read_text().strip()==start+' '+current
    checkpoint.write_text('blocked '+current+'\n')
    (rules/'paused').touch()
    run(call_boot)
    run(call_daily)
    assert (root/'network-log').read_text().splitlines()==['direct-meta']*2
    (rules/'paused').unlink()
    assert run(call_daily,'direct-up',False).returncode==76
    assert checkpoint.read_text().strip()=='blocked '+current and snapshot()==before
    checkpoint.unlink()
    (root/'delays').unlink(missing_ok=True)
    write('network-log','')
    write('reject-label','1')
    run(call_daily,'direct-up',False)
    assert not (root/'delays').exists() and snapshot()==before
    write('network-log','')
    run('export PATH="$FIX/bin:$PATH"; sh fs/usr/libexec/routing-rules/check-scheduled.sh','direct-up',False)
    assert (root/'network-log').read_text().splitlines()==['direct-meta'] and snapshot()==before
    (root/'reject-label').unlink()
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
        write('new-manifest',manifest('new',b'newgood',True,size))
        write('timeout-log','')
        run('export PATH="$FIX/bin:$PATH"; sh fs/usr/libexec/routing-rules/update-release.sh update','bad-digest',False)
        assert (root/'timeout-log').read_text().splitlines()==[
            'direct-meta 12 45 1024 30 1048576',f'direct-asset 12 {seconds} 1024 30 {size}',
            f'proxy-asset 12 {seconds} 1024 30 {size}']
    # Returning to the latest version still fetches its current official
    # manifest. Only a regular, digest-verified file in the named snapshot
    # can replace downloading that particular asset.
    latest=manifest('new',b'newgood')
    write('new-manifest',manifest('new',b'newgood',True))
    cached=rules/'releases'/hashlib.sha256(latest.encode()).hexdigest()
    cached.mkdir()
    (cached/'release').write_text(latest,encoding='utf8',newline='\n')
    (cached/'catalog.json').write_bytes(b'newgood')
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
    (cached/'catalog.json').write_bytes(b'corrupt')
    resume(False)
    (cached/'catalog.json').unlink()
    write('external-asset','newgood')
    run(f'ln -s "$FIX/external-asset" "{cached.relative_to(root).as_posix()}/catalog.json"')
    resume(False)
    print('PASS direct/proxy fallback, slow-link budgets, verified stored assets, corrupt/symlink rejection, retry and selection retention')

    # Exercise the actual transfer loop offline. Never read a real node or run curl.
    pack=(sources/'engine/pack.sh').read_text('utf8')
    loop=pack[pack.index('transfer() {'):pack.index('[ ! -L "$pack" ]')]
    assert 'download() {' in loop
    fixture=loop+r'''
set -eu
stage="$FIX"
fail(){ exit 75; }
ports(){ echo 1080; }
sleep(){ echo "wait-$1"; }
valid(){ [ "$(cat "$1")" = verified ]; }
curl(){
    test "$1" = -q || exit 83
    case "$2" in
        --noproxy) route=D;;
        --proxy) test "$3" = socks5h://127.0.0.1:1080 || exit 84; route=P;;
        *) exit 85;;
    esac
    case "$*" in
        *"--proto =https --proto-redir =https --connect-timeout "*" --max-time 33 --max-filesize 4357 --speed-limit 1024 --speed-time 25 -o $stage/dl https://example.invalid/guard.srs") :;;
        *) exit 86;;
    esac
    [ ! -e "$stage/dl" ] || exit 87
    echo "$route-$connect"
    set -- $codes; rc=$1; shift; codes="$*"
    case "$rc" in
        bad) echo corrupt > "$stage/dl";return 0;;
        0) echo verified > "$stage/dl";;
        *) echo partial > "$stage/dl";return "$rc";;
    esac
}
codes=$MODE
echo retained > "$FIX/accepted"
download https://example.invalid/guard.srs "$FIX/accepted" 4357 valid
'''
    for codes, trace, good in [
        ('0','D-8',True),
        ('28 0','D-8 P-8',True),
        ('28 28 0','D-8 P-8 wait-2 D-18',True),
        ('7 35 18 28 56 0','D-8 P-8 wait-2 D-18 P-18 wait-5 D-18 P-18',True),
        ('28 28 28 28 28 28','D-8 P-8 wait-2 D-18 P-18 wait-5 D-18 P-18',False),
        ('bad bad','D-8 P-8',False),
        ('60 60','D-8 P-8',False),
        ('22 22','D-8 P-8',False),
    ]:
        x=run(fixture,codes,good)
        assert x.returncode==(0 if good else 75) and x.stdout.split()==trace.split(),(codes,x)
        assert (root/'accepted').read_text().strip()==('verified' if good else 'retained')
    print('PASS bounded per-file native retries, hash checks and retention')
    # Exercise the exact download loop across multiple shards. The hint applies
    # only to the first direct attempt on fixed-tag extension binaries.
    batch=fixture.split('codes=$MODE')[0].replace(
        ' --max-time 33 --max-filesize 4357 ', ' --max-time $t --max-filesize $max '
    ).replace('https://example.invalid/guard.srs', '$url').replace(
        'echo "$route-$connect"', 'echo "$route-$connect-$t"'
    )+r'''
filter_valid(){ valid "$1"; }
raw=https://raw.githubusercontent.com/Ghostdehole/routing-rules/extensions-example/sing-box
shard(){ download "$raw/$1.srs" "$FIX/accepted" 4357 filter_valid; }
codes="28 0 28 0 28 0 28 28 0 0"
shard one; shard two
download "$raw/large.srs" "$FIX/accepted" 2097152 filter_valid
shard retry; shard recovered
test -z "$codes"
codes="bad 0 bad 0 0 28 0 28 0 0"
shard corrupt1; shard corrupt2; shard normal
shard one; shard two
download https://example.invalid/guard.srs "$FIX/accepted" 4357 filter_valid
test -z "$codes"
'''
    batched=run(batch)
    assert batched.stdout.split()==(
        'D-8-33 P-8-33 D-8-33 P-8-33 D-2-6 P-8-165 '
        'D-2-6 P-8-33 wait-2 D-18-33 D-8-33 '
        'D-8-33 P-8-33 D-8-33 P-8-33 D-8-33 '
        'D-8-33 P-8-33 D-8-33 P-8-33 D-8-33'
    ).split(),batched
    print('PASS bounded first probe, full proxy and retry budgets, hash failure and host isolation')
    jobs=(sources/'engine/jobs.sh').read_text('utf8')
    classify=jobs[jobs.index('if [ "$code" = failed ];then'):jobs.index("printf '%s %s %s %s %s")]
    for issue, expected in [
        ('Published priority crosses a locally assigned rule: Example','priority'),
        ('Published priority conflicts with a local reorder near Example','priority'),
        ('Missing, foreign or reordered anchor: CN','priority'),
        ('unrelated validation failure','failed'),
        ('Unable to download and verify the official rule release','download'),
        ('no verified copy of part.srs, keeping installed release','download'),
        ('restored and running again','restored'),
        ('recovery_unconfirmed','recovery'),
    ]:
        write('check.log','Verified rule download through local PassWall2.\nNative: local proxy OK part.srs\n'+issue+'\n')
        x=run('set -eu;code=failed;log="$FIX/check.log"\n'+classify+'\necho "$code"')
        assert x.stdout.strip()==expected,(issue,x)
    print('PASS recovered transfers cannot mask policy conflicts or other failures in LuCI')
