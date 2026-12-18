"""Exercise the real updater transaction, with a local fixture in place of the router services."""
from pathlib import Path
import hashlib
import os
import re
import subprocess
import tempfile

source = Path(__file__).resolve().parents[1] / 'personal/rules/update-release.sh'
bash = 'C:/Program Files/Git/bin/bash.exe' if os.name == 'nt' else '/bin/bash'
with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    posix = subprocess.check_output([bash, '-c', 'pwd'], cwd=root, text=True).strip()
    def write(file, data):
        path=root/file
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data.encode())
        return path
    def run(cmd, *, ok=True):
        p=subprocess.run([bash,'-c','export PATH="$FIX/bin:$PATH"; '+cmd],cwd=root,
            env=dict(os.environ,FIX=posix,MSYS='winsymlinks:sys'),capture_output=True,text=True)
        assert (p.returncode==0)==ok,(p.returncode,p.stdout,p.stderr)
        return p.stdout+p.stderr
    script=re.sub(r'(?<![\w./])/(?:tmp|etc|www|var|proc|usr/share|usr/libexec)(?=/|\b)',lambda m:posix+'/fs'+m[0],source.read_text('utf8'))
    write('fs/tool/update.sh',script);write('fs/tool/release-helper.lua','fixture')
    # These minimal synthetic releases exercise the old seven-file path;
    # test the paired native transaction separately with a real, pinned archive.
    write('fs/tool/engine/transaction.sh','''rrdir="$scriptdir/engine"
rr_guard=0
rr_dirty=0
rr_manifest(){ printf '%s/manifest.json\n' "$1"; }
rr_preflight(){ rr_cache=; rr_source=; }
rr_stage(){ :; }
rr_switch(){ :; }
rr_unswitch(){ test ! -e "$FIX/fail-slot"; }
''')
    write('fs/tool/engine/health.sh','''#!/bin/sh
echo checked >>"$FIX/health-log"
test ! -e "$FIX/fail-health"
''').chmod(0o755)
    for tool in ('gate','prune','state'):
        write('fs/tool/engine/'+tool+'.sh','#!/bin/sh\nexit 0\n').chmod(0o755)
    base='fs/usr/share/routing-rules'
    cfg='fs/etc/config/passwall2'
    active='fs/tmp/etc/passwall2/acl/acl_default.json'
    ui='fs/www/luci-static/resources/pw2-platform/services.json'
    cache='fs/tmp/etc/passwall2_tmp/singbox_srss'
    (root/ui).parent.mkdir(parents=True);(root/active).parent.mkdir(parents=True)
    write('fs/tmp/sysinfo/board_name','glinet,gl-mt3600be')
    write(cfg,'private original configuration')
    def release(tag):
        contents={k:tag+'/'+k for k in ['policy.json','catalog.json','cn-supplement.srs','education-direct.srs','ads.srs'] + (['geoip.dat','geosite.dat'] if tag=='good' else [])}
        manifest=tag+'\n'+''.join(f'{hashlib.sha256(v.encode()).hexdigest()} {len(v)} {k}\n' for k,v in contents.items())
        pointer='releases/'+hashlib.sha256(manifest.encode()).hexdigest()
        for k,v in dict(contents,release=manifest).items(): write(f'{base}/{pointer}/{k}',v)
        write(f'{base}/{pointer}/services.json',tag);write('manifest-'+tag,manifest)
        return pointer
    a,b=release('good'),release('bad')
    expired,modified=release('expired'),release('modified')
    write(f'{base}/{modified}/geo','local diagnostic file which shares a filename prefix')
    write('bin/lua','''#!/bin/sh
case "$2" in
  manifest) cat "$FIX/manifest-$(cat "$3")";;
  catalog|selections) exit 0;;
  ads) if [ -f "$FIX/old-layout" ]; then
           test "$5" = present || exit 3
           test -s "$6/ads.srs" || exit 4
           sed 's/old-order/new-order/g' "$3/passwall2" > "$3/repaired" && mv "$3/repaired" "$3/passwall2"
       fi;;
  sync) test -s "$5/policy.json";;
  swap) mv -Tf "$3" "$4";;
  references) echo geosite-cn;;
  semantic) cat "$3/passwall2";;
  test) test "$(cat "$3")" = ready;;
  *) exit 2;;
esac
''')
    write('bin/uci','''#!/bin/sh
case "$*" in *sing_box_file) echo "$FIX/fs/tool/engine/launch.sh";; *v2ray_location_asset) printf '%s/fs/usr/share/routing-rules/current/\n' "$FIX";; esac
''')
    write('bin/ucode','''#!/bin/sh
case "$2" in *'rows=[]'*) cut -d/ -f1 "$3/policy.json" | tr -d '\\n';; esac
''')
    write('bin/geoview','#!/bin/sh\ntouch "$FIX/unexpected-conversion";exit 41\n')
    write('fs/tool/engine/launch.sh','#!/bin/sh\nexec sing-box "$@"\n').chmod(0o755)
    write('bin/sing-box','''#!/bin/sh
if [ "$1" = check ]; then test "$(cat "$3")" = ready; else echo '{"rules":[{}]}' > "$4"; fi
''')
    write('bin/pidof','#!/bin/sh\necho 91 92\n')
    write('fs/proc/91/cmdline','sing-box\0run\0-c\0/tmp/unrelated.json\0')
    write('fs/proc/92/cmdline','sing-box\0run\0-c\0'+posix+'/'+active+'\0')
    write('bin/sleep','#!/bin/sh\nexit 0\n')
    write('bin/seq','#!/bin/sh\necho 1\n')
    write('bin/flock','#!/bin/sh\nexit 0\n')
    write('bin/curl','''#!/bin/sh
case "$*" in
  *127.0.0.1:8080/*) while [ "$1" != -o ]; do shift; done
      if [ -e "$FIX/fail-ui" ]; then echo stale > "$2"; else cp "$FIX/fs/www/luci-static/resources/pw2-platform/services.json" "$2"; fi;;
  *) echo request >> "$FIX/netlog"; [ -f "$FIX/online" ] || exit 7
     while [ "$1" != -o ]; do shift; done; cat "$FIX/online" > "$2";;
esac
''')
    write('fs/etc/init.d/passwall2','''#!/bin/sh
tag=$(head -n1 "$FIX/fs/usr/share/routing-rules/current/release")
echo "$tag" >> "$FIX/start-tags"
value=ready
if [ -e "$FIX/fail-all" ] || [ "$tag" = "$(cat "$FIX/fail-one" 2>/dev/null)" ]; then value=broken; fi
if [ -e "$FIX/fail-activation" ]; then rm "$FIX/fail-activation"; value=broken; fi
mkdir -p "$FIX/fs/tmp/etc/passwall2/acl"
printf %s "$value" > "$FIX/fs/tmp/etc/passwall2/acl/acl_default.json"
''')
    # Use the Windows-provided UNIX tools only inside this disposable tree.
    run('chmod +x bin/* fs/etc/init.d/passwall2')
    def link_setup():
        run(f'cd {base} && ln -sfT {b} current && ln -sfT {a} previous')
        run(f'ln -sfT "$FIX/{base}/current/services.json" {ui}')
    def invoke(action,**kwargs): return run('sh fs/tool/update.sh '+action,**kwargs)
    link_setup()
    expected_cfg=(root/cfg).read_bytes()
    invoke('rollback-check')
    assert not (root/active).exists() and not (root/cache).exists() and not (root/'netlog').exists()
    invoke('rollback')
    assert run(f'head -n1 {base}/current/release').strip()=='good'
    assert (root/'start-tags').read_text().splitlines()==['good']
    assert not (root/'unexpected-conversion').exists() and (root/base/'paused').is_file()
    assert not (root/'netlog').exists() and (root/cfg).read_bytes()==expected_cfg
    assert not (root/base/expired).exists() and (root/base/modified/'geo').is_file()
    # Preserve the previous pointer even if the current symlink has disappeared.
    link_setup()
    run(f'rm {base}/current'); (root/active).unlink()
    invoke('rollback-check');invoke('rollback')
    assert run(f'head -n1 {base}/current/release').strip()=='good' and not (root/'netlog').exists()
    # The normal current link may also point to a release directory that no longer exists.
    b=release('bad');link_setup()
    (root/base/b).rename(root/'missing-current')
    invoke('rollback-check');invoke('rollback')
    assert run(f'readlink {base}/current').strip()==a and not (root/'netlog').exists()
    # A failed activation which also fails to restore the service must say so.
    b=release('bad');link_setup();write('fail-all','1');write(active,'broken')
    diagnostic=invoke('rollback',ok=False)
    assert 'service recovery is unconfirmed' in diagnostic and (root/'start-tags').read_text().splitlines()[-2:]==['good','bad'],diagnostic
    assert run(f'readlink {base}/current').strip()==b
    assert run(f'readlink {base}/previous').strip()==a and (root/base/a/'release').is_file()
    (root/'fail-all').unlink()
    # A single schedule pass repairs missing derivative files for the same version.
    write('online','bad');write(active,'ready');(root/base/'paused').unlink(missing_ok=True)
    run(f'rm {base}/current/services.json {ui}')
    assert 'needs derived' in invoke('check',ok=False)
    assert run(f'readlink {base}/previous').strip()==a
    invoke('update')
    assert run(f'cat {ui}')=='bad' and not (root/'unexpected-conversion').exists()
    assert not os.path.lexists(root/base/'previous') and not (root/base/a).exists()
    assert (root/base/modified/'geo').is_file() and run(f'readlink {base}/current').strip()==b
    assert 'No previous subscription release' in invoke('rollback-check',ok=False)
    assert 'Already current' in invoke('update') and (root/cfg).read_bytes()==expected_cfg
    # Same feed, old adapter order. Preview changes nothing. The first
    # update repairs the order and the next one must leave the core alone.
    write('old-layout','1');write(cfg,'old-order chosen-node')
    before=(root/'start-tags').read_bytes()
    assert 'Verified' in invoke('check')
    assert (root/cfg).read_text()=='old-order chosen-node' and (root/'start-tags').read_bytes()==before
    assert 'Installed' in invoke('update')
    assert (root/cfg).read_text()=='new-order chosen-node'
    assert 'Already current' in invoke('update')
    assert (root/'start-tags').read_bytes()==before+b'bad\n'
    assert not (root/'unexpected-conversion').exists()
    # A running process alone must never mask a failed native slot reversal
    # or a missing DNS / firewall path. Faults occur after the UCI swap.
    write(f'{base}/{b}/active-slot','a\n')
    for fault in ('fail-slot','fail-health','fail-ui','healthy'):
        write(cfg,'old-order chosen-node')
        write(fault,'1')
        write('fail-activation','1')
        starts=(root/'start-tags').read_bytes()
        outcome=invoke('update',ok=False)
        assert (root/cfg).read_text()=='old-order chosen-node'
        assert run(f'readlink {base}/current').strip()==b
        if fault=='healthy':
            assert 'restored and running again' in outcome and 'Diagnostics in' not in outcome,outcome
            assert (root/'start-tags').read_bytes()==starts+b'bad\nbad\n'
        else:
            assert 'service recovery is unconfirmed' in outcome and 'restored and running again' not in outcome,outcome
            if fault=='fail-slot':
                assert (root/'start-tags').read_bytes()==starts+b'bad\n'
        (root/fault).unlink()
    assert (root/'health-log').read_text().splitlines()==['checked']*3
    print('PASS offline preview/activation without runtime, missing current pointer, checked recovery failure, same-version repair and retry')
