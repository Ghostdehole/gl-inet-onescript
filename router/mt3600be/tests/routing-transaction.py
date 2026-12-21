"""Run the shipped transactions in a private tree with synthetic router services."""
from pathlib import Path
import os
import re
import subprocess
import tempfile

component = Path(__file__).resolve().parents[1]
src = component / 'personal/rules/engine'
bash = 'C:/Program Files/Git/bin/bash.exe' if os.name == 'nt' else '/bin/bash'
with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    pwd = subprocess.check_output([bash, '-c', 'pwd'], cwd=root, text=True).strip()
    paths = r'(?<![\w./])/(?:tmp|etc|usr|var|proc)(?=/|\b)'
    home = 'fs/usr/libexec/routing-rules/engine/'
    opts = 'fs/etc/mt3600be-routing/options.json'
    cfg = 'fs/etc/config/passwall2'
    store = 'fs/usr/share/routing-rules/current'
    guard = 'fs/tmp/mt3600be-routing'

    def write(path, data):
        dest = root / path
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data.encode())
        dest.chmod(0o700)

    def localize(name):
        return re.sub(paths, lambda m: pwd + '/fs' + m[0], (src / name).read_text('utf8'))

    def run(cmd, ok=True):
        p = subprocess.run([bash, '-ec', 'export PATH="$FIX/bin:$PATH"; ' + cmd],
                           env=dict(os.environ, FIX=pwd), cwd=root, text=True,
                           encoding='utf8', errors='replace', capture_output=True, timeout=60)
        assert (p.returncode == 0) == ok, (cmd, p.returncode, p.stdout, p.stderr)
        return p.stdout + p.stderr

    # Same canonical tag, changed native data. First adoption and A/B swaps must
    # both restore the exact old selector if startup fails after activation.
    write(home + 'transaction.sh', localize('transaction.sh'))
    write(home + 'pack.sh', '''#!/bin/sh
case "$1" in
    list) test ! -e "$FIX/fail-copy" || exit 1; cat "$3/index.json";;
    fetch) test ! -e "$FIX/stop" && test "$(cat "$5")" = pins || exit 1; echo "$3/new";;
    cache) echo "$3/old";;
    filters-prepare|filters-check|phishing-check|phishing-prepare)
        test -z "${4:-}" || test "$(cat "$4")" = pins || exit 1
        echo "$1" >>"$FIX/downloads"
        test "$1" != phishing-prepare || test ! -e "$FIX/corrupt" || exit 1
        echo "$FIX/testpack";;
    *) exit 2;;
esac
''')
    write('bin/lua', '''#!/bin/sh
case "$1 $2" in
    *portable.lua*) echo ok;;
    *"bundle.lua receipt")
        test "$3" = "$FIX/work/meta" && test "$4" = tag || exit 1
        if [ -z "${5:-}" ];then echo "digest 12";else
            test "$(cat "$5")" = publication && test ! -e "$FIX/mix" || exit 1
            echo pins
        fi;;
    *"bundle.lua manifest") test "$4" = "$FIX/work/full-receipt";;
    *"options.lua encode") echo "$3";;
    *"options.lua bits") cat "$FIX/fs/etc/mt3600be-routing/options.json";;
    *"options.lua get")
        case "$3" in balanced_filter) k=7;; phishing_active) k=8;; *)exit 1;;esac
        file="$FIX/fs/etc/mt3600be-routing/options.json"
        if [ -n "$4" ];then file="$4";fi
        cut -c "$k" "$file";;
    *"filters.lua filter-fresh") test ! -e "$FIX/expired";;
    *"bridge.lua preview") echo engine;;
    *) exit 2;;
esac
''')
    for name in ['index.json','router-manifest.json','SHA256SUMS','router.tar.gz']:
        write('work/extension/' + name, 'new\n')
        write(store + '/slot-a/' + name, 'old\n')
    write('work/release', 'tag\n')
    base = '''
scriptdir="$FIX/fs/usr/libexec/routing-rules"
work="$FIX/work"; newdir="$FIX/fs/usr/share/routing-rules/current"
tag=tag; offline=0; core=true; new_pointer=same; old_pointer=same
err(){ echo "$1";exit 1; }
unavailable(){ err "$@"; }
copy_atomic(){ cp "$1" "$2"; }
download(){
    test "$1" = https://github.com/Ghostdehole/routing-rules/releases/download/tag/release.json &&
        test "$3" = 12 && test "$4" = digest || exit 1
    echo publication > "$2"
}
regular_file(){ test -f "$1" && test ! -L "$1"; }
. "$scriptdir/engine/transaction.sh"
'''
    write(store + '/active-slot','a\n')
    write('stop', 'fetch failed')
    assert 'retained' in run(base + 'rr_preflight', False)
    (root/'stop').unlink()
    write('mix','withdrawn or mismatched attachment')
    assert 'Mixed publication' in run(base+'rr_preflight',False)
    (root/'mix').unlink()
    run(base + 'core=false; rr_preflight', False)
    assert (root/store/'active-slot').read_text().strip() == 'a'
    assert 'copy failed' in run(base + 'rr_preflight;touch "$FIX/fail-copy";rr_stage',False)
    (root/'fail-copy').unlink()
    assert not list((root/store).glob('.slot-*'))
    run(base + '''
rr_preflight; rr_stage; rr_switch
test "$(cat "$newdir/active-slot")" = b
test "$(cat "$newdir/slot-b/pins")" = pins
copy_atomic(){ :; }
if rr_unswitch;then exit 1;fi
test "$(cat "$newdir/active-slot")" = b
copy_atomic(){ cp "$1" "$2"; }
rr_unswitch;rr_unswitch
test "$(cat "$newdir/active-slot")" = a
test "$(cat "$newdir/slot-a/index.json")" = old
''')
    (root/store/'active-slot').unlink()
    run(base + 'offline=1;rr_preflight', False)
    write('fs/etc/mt3600be-routing/legacy-releases', 'tag\n')
    run(base + 'offline=1;rr_preflight')
    run(base + '''
rr_preflight; rr_stage; rr_switch
test "$(cat "$newdir/active-slot")" = a; rr_unswitch
test ! -e "$newdir/active-slot"
''')

    # No real process, network, nftables or UCI access in these jobs.
    write(store + '/active-slot','a\n')
    write('fs/tmp/sysinfo/board_name', 'glinet,gl-mt3600be\n')
    write('fs/etc/version.build', '1204\n')
    write(guard + '/native.json', 'synthetic\n')
    for flags,calls in [('00',[]),('01',['phishing']),('10',['filters']),('11',['filters','phishing'])]:
        write(opts,'001010'+flags+'111\n')
        write('downloads','')
        run(base+'action=check;rr_preflight;test "$want_filters" = '+str(int(bool(calls))))
        assert (root/'downloads').read_text().splitlines()==[part+'-check' for part in calls]
    write('corrupt','corrupt feed')
    assert 'Keeping current release' in run(base+'action=update;rr_preflight',False)
    assert (root/store/'active-slot').read_text().strip()=='a'
    (root/'corrupt').unlink()
    write(opts,'00101000111\n')
    original = b"config global_forwarding\n\toption tcp_proxy_way 'tproxy'\nconfig nodes 'SavedChoice'\n"
    write(cfg,original.decode())
    write(home+'control.sh',localize('control.sh'))
    write(home+'state.sh','''#!/bin/sh
case "$1" in
    rev) echo 0123456789abcdef01234567;;
    quiet) test ! -f "$FIX/pending";;
    integrity) test ! -f "$FIX/modified";;
    *) exit 2;;
esac
''')
    write('bin/uci',r'''#!/bin/sh
case "$*" in
    *tcp_proxy_way) awk -F"'" '/tcp_proxy_way/{print $2}' "$FIX/fs/etc/config/passwall2";;
    *sing_box_file) echo "$FIX/fs/usr/libexec/routing-rules/engine/launch.sh";;
    *) exit 2;;
esac
''')
    for name in ['flock', 'nohup', 'sleep']:
        write('bin/'+name,'#!/bin/sh\nexit 0\n')
    write('bin/timeout','#!/bin/sh\nshift\nexec "$@"\n')
    write('fs/usr/bin/sing-box', '#!/bin/sh\ntest ! -e "$FIX/invalid"\n')
    write(home+'protect.sh','#!/bin/sh\nexit 0\n')
    write(home+'gate.sh','''#!/bin/sh
echo "$1" >>"$FIX/gated"
if [ "$1" = off ] && [ -f "$FIX/off-fails" ];then
    cat "$FIX/fs/etc/mt3600be-routing/options.json" >>"$FIX/when-off"
    exit 1
fi
''')
    write(home+'health.sh','#!/bin/sh\ntest ! -e "$FIX/unhealthy"\n')
    write('fs/etc/init.d/passwall2','''#!/bin/sh
echo "$1" >>"$FIX/count"
if test -f "$FIX/failstart";then rm "$FIX/failstart";exit 1;fi
if test -f "$FIX/failhealth";then
    mv "$FIX/failhealth" "$FIX/unhealthy"
else
    rm -f "$FIX/unhealthy"
fi
''')
    run(f'sha256sum {pwd}/{guard}/native.json > {guard}/prepared')
    ctl = 'bash '+home+'control.sh '
    cmd = ctl+'apply 10101001200 redirect 0123456789abcdef01234567'
    assert 'stale' in run(cmd + '0',False)
    for failure in ['pending','modified','invalid','expired','corrupt']:
        write(failure,'blocked')
        run(cmd,False)
        (root/failure).unlink()
    assert not (root/'gated').exists()
    for failure in ['failstart','failhealth']:
        write(failure,'fail')
        assert 'restored' in run(cmd,False)
        assert (root/cfg).read_bytes() == original
        assert (root/opts).read_bytes() == b'00101000111\n'
        assert (root/'gated').read_text().endswith('on\noff\n')
    assert 'verified' in run(cmd)
    assert (root/opts).read_bytes() == b'10101001200\n'
    assert (root/cfg).read_bytes() == original.replace(b'tproxy', b'redirect')
    assert 'verified' in run(ctl+'apply 00101000111 tproxy 0123456789abcdef01234567')
    assert (root/cfg).read_bytes() == original
    # An interrupted job must be recoverable even after its client disconnected.
    crash = guard+'/apply.abcdefgh'
    write(crash+'/pending','1')
    write(crash+'/before.json','00101000111\n')
    write(crash+'/after.json','10101001200\n')
    write(opts,'10101001200\n')
    assert 'restored' in run(ctl+'recover "' + pwd+'/'+crash+'"')
    assert not (root/crash).exists()
    assert (root/opts).read_bytes() == b'00101000111\n'
    # If the writer is gone, the watcher must restore first, even when
    # every attempt to remove the transition guard fails.
    write('fs/tmp/rr2-mt3600be-gate','rr2-transition-v1\n')
    write('off-fails','1')
    write(crash+'/pending','2147483647')
    write(crash+'/before.json','00101000111\n')
    write(crash+'/after.json','10101001200\n')
    write(opts,'10101001200\n')
    output=run(ctl+'watch "' + pwd+'/'+crash+'"',False)
    assert 'transition_guard_unconfirmed' in output and 'restored' not in output,output
    assert (root/opts).read_bytes()==b'00101000111\n'
    assert (root/'when-off').read_bytes()==b'00101000111\n'*3
    write(crash+'/pending','2147483647')
    write('failstart','broken')
    write(opts,'10101001200\n')
    output=run(ctl+'watch "' + pwd+'/'+crash+'"',False)
    assert 'recovery_unconfirmed' in output and 'restored' not in output
    assert (root/'when-off').read_bytes()==b'00101000111\n'*3
    # Exercise the real release check. A failed nft query is not proof of
    # absence, nor is a successful delete sufficient if the table is listed.
    write('transition.sh',localize('gate.sh'))
    write('bin/nft','''#!/bin/sh
case "$*" in
    'list tables')
        test ! -e "$FIX/query-failed" || exit 1
        if test -e "$FIX/exists";then echo 'table ip rr2_transition';fi;;
    'list chain ip rr2_transition block_public_during_restart') exit 0;;
    'delete table ip rr2_transition') test -e "$FIX/stuck" || rm "$FIX/exists";;
    *) exit 2;;
esac
''')
    write('exists','1')
    for fault in ('query-failed','stuck'):
        write(fault,'1')
        run('sh transition.sh off',False)
        assert (root/'fs/tmp/rr2-mt3600be-gate').exists() and (root/'exists').exists()
        (root/fault).unlink()
    run('sh transition.sh off')
    assert not (root/'fs/tmp/rr2-mt3600be-gate').exists() and not (root/'exists').exists()
    write(home+'jobs.sh',localize('jobs.sh'))
    write('fs/usr/share/routing-rules/.pending/owner','fixture')
    queue='sh '+home+'jobs.sh queue update 0123456789abcdef01234567 10101001200 tproxy'
    assert run(queue).strip()=='recovery' and not (root/guard/'job').exists()
    assert 'recovery_unconfirmed' in run(cmd,False)
    print('PASS offline baseline/native, A/B rollback, stale/pending/integrity, dry-run, startup and health failure, apply and crash recovery')
