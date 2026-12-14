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
    # test the paired V2 transaction separately with a real, pinned archive.
    write('fs/tool/v2/transaction.sh','''rrdir="$scriptdir/v2"
rr_guard=0
rr_dirty=0
rr_preflight(){ :; }
rr_stage(){ :; }
rr_switch(){ :; }
rr_unswitch(){ :; }
''')
    for tool in ('gate','prune'):
        write('fs/tool/v2/'+tool+'.sh','#!/bin/sh\nexit 0\n').chmod(0o755)
    base='fs/usr/share/routing-rules'
    cfg='fs/etc/config/passwall2'
    active='fs/tmp/etc/passwall2/acl/acl_default.json'
    ui='fs/www/luci-static/resources/pw2-platform/catalog-v1.json'
    cache='fs/tmp/etc/passwall2_tmp/singbox_srss'
    (root/ui).parent.mkdir(parents=True);(root/active).parent.mkdir(parents=True)
    write('fs/tmp/sysinfo/board_name','glinet,gl-mt3600be')
    write(cfg,'private original configuration')
    def release(tag):
        contents={k:tag+'/'+k for k in ['geosite.dat','geoip.dat','policy.json','catalog.json','cn-supplement.srs','education-direct.srs']}
        manifest=tag+'\n'+''.join(f'{hashlib.sha256(v.encode()).hexdigest()} {len(v)} {k}\n' for k,v in contents.items())
        pointer='releases/'+hashlib.sha256(manifest.encode()).hexdigest()
        for k,v in dict(contents,release=manifest).items(): write(f'{base}/{pointer}/{k}',v)
        write(f'{base}/{pointer}/catalog-v1.json',tag);write('manifest-'+tag,manifest)
        return pointer
    a,b=release('good'),release('bad')
    expired,modified=release('expired'),release('modified')
    write(f'{base}/{modified}/geo','local diagnostic file which shares a filename prefix')
    write('bin/lua','''#!/bin/sh
case "$2" in
  manifest) cat "$FIX/manifest-$(cat "$3")";;
  catalog|selections|ads) exit 0;;
  sync) test -s "$5/policy.json";;
  swap) mv -Tf "$3" "$4";;
  references) echo geosite-cn;;
  cache-list) echo geosite-cn.srs;;
  semantic) cat "$3/passwall2";;
  test) test "$(cat "$3")" = ready;;
  *) exit 2;;
esac
''')
    write('bin/uci','''#!/bin/sh
case "$*" in *v2ray_location_asset) printf '%s/fs/usr/share/routing-rules/current/\n' "$FIX";; esac
''')
    write('bin/ucode','''#!/bin/sh
case "$2" in *'rows=[]'*) cut -d/ -f1 "$3/policy.json" | tr -d '\\n';; esac
''')
    write('bin/geoview','''#!/bin/sh
if echo "$*" | grep -q -- '-action convert'; then
    while [ "$1" != -output ]; do shift; done
    printf SRS-test > "$2"
else
    printf '%s\n' cn us private telegram google github youtube steam chaoxing 'geolocation-!cn'
    awk 'BEGIN { for(i=1;i<=1200;i++) print "x"i }'
fi
''')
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
  *127.0.0.1:8080/*) while [ "$1" != -o ]; do shift; done; cp "$FIX/fs/www/luci-static/resources/pw2-platform/catalog-v1.json" "$2";;
  *) echo request >> "$FIX/netlog"; [ -f "$FIX/online" ] || exit 7
     while [ "$1" != -o ]; do shift; done; cat "$FIX/online" > "$2";;
esac
''')
    write('fs/etc/init.d/passwall2','''#!/bin/sh
tag=$(head -n1 "$FIX/fs/usr/share/routing-rules/current/release")
echo "$tag" >> "$FIX/start-tags"
value=ready
if [ -e "$FIX/fail-all" ] || [ "$tag" = "$(cat "$FIX/fail-one" 2>/dev/null)" ]; then value=broken; fi
mkdir -p "$FIX/fs/tmp/etc/passwall2/acl"
printf %s "$value" > "$FIX/fs/tmp/etc/passwall2/acl/acl_default.json"
''')
    # Use the Windows-provided UNIX tools only inside this disposable tree.
    run('chmod +x bin/* fs/etc/init.d/passwall2')
    def link_setup():
        run(f'cd {base} && ln -sfT {b} current && ln -sfT {a} previous')
        run(f'ln -sfT "$FIX/{base}/current/catalog-v1.json" {ui}')
    def invoke(action,**kwargs): return run('sh fs/tool/update.sh '+action,**kwargs)
    link_setup()
    expected_cfg=(root/cfg).read_bytes()
    invoke('rollback-check')
    assert not (root/active).exists() and not (root/cache).exists() and not (root/'netlog').exists()
    invoke('rollback')
    assert run(f'head -n1 {base}/current/release').strip()=='good'
    assert (root/'start-tags').read_text().splitlines()==['good']
    assert (root/cache/'geosite-cn.srs').read_bytes().startswith(b'SRS') and (root/base/'paused').is_file()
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
    (root/'fail-all').unlink()
    # A single schedule pass repairs missing derivative files for the same version.
    write('online','bad');write(active,'ready');(root/base/'paused').unlink(missing_ok=True)
    run(f'rm {base}/current/catalog-v1.json {ui} {cache}/geosite-cn.srs')
    assert 'needs derived' in invoke('check',ok=False)
    invoke('update')
    assert run(f'cat {ui}')=='bad' and (root/cache/'geosite-cn.srs').read_bytes().startswith(b'SRS')
    assert run(f'readlink {base}/previous').strip()==a
    assert 'Already current' in invoke('update') and (root/cfg).read_bytes()==expected_cfg
    print('PASS offline preview/activation without runtime, missing current pointer, checked recovery failure, same-version repair and retry')
