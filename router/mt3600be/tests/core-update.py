"""Run the core installer with disposable, checksum-pinned binaries and offline router services."""
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile

component = Path(__file__).resolve().parents[1]
source = (component / 'personal/core-update.sh').read_text('utf8')
slot = (component / 'personal/rules/engine/core-slot.sh').read_text('utf8')
bash = 'C:/Program Files/Git/bin/bash.exe' if os.name == 'nt' else '/bin/bash'
home = 'usr/libexec/routing-rules/engine/'
active = 'tmp/etc/passwall2/acl/acl_default.json'
prior = '06e34794f5f14a7c5997c61242fef8fe3749b218521901ffaf2cda36f48ff915'
target = '64063d770d2d366090b59e7f66b80f4c30c8f63b7e6a17620ccfe3723972ba74'
assert prior in source and target in source and target in (component / 'build/payload.py').read_text('utf8')
assert prior in slot and target in slot


def core(version):
    return f'''#!/bin/sh
case "$1" in
    version) echo "sing-box version {version}";;
    check)
        echo "check {version}" >>"$FIX/events"
        test "$2" = -c && test "$3" = "$FIX/tmp/etc/passwall2/acl/acl_default.json" && test -s "$3" && test "$MODE" != preflight;;
    *) exit 2;;
esac
'''.encode()


old, new = core('1.14.9'), core('1.14.11')


def localize(fix, text):
    if not re.fullmatch(r'/[\w./-]+', fix) or fix == '/':
        raise ValueError('Unsafe test path')
    script = text.replace(prior, hashlib.sha256(old).hexdigest()).replace(target, hashlib.sha256(new).hexdigest())
    if os.name == 'nt' and text == slot:
        # Git Bash on NTFS cannot report a POSIX 0700 directory. Keep the
        # type, symlink, link count, inode and digest checks on both platforms.
        mode_line, = (line for line in script.splitlines() if 'drwx------' in line)
        script = script.replace(mode_line, '        :')
    script = re.sub(r'(?<![\w./])/(?:etc|usr|tmp|proc|var|lib)(?=/|\b)', lambda m: fix + m[0], script)
    paths = set(re.findall(r'(?<![\w./])/[a-zA-Z][\w./-]*', script.replace(fix, 'FIX')))
    if paths - {'/bin/sh', '/dev/null'} or 'real=' + fix + '/usr/bin/sing-box\n' not in script:
        raise ValueError(f'Unisolated updater paths: {paths}')
    return script

# Stop the updater between real disk operations, bypassing its EXIT handler.
staged = 'clean && "$home/entry-guard.sh" status && running &&'
activated = 'restart && [ "$(sha /etc/config/passwall2)"'
cuts = {'partial': staged, 'extra-link': staged, 'activated': activated,
        'owner-edit': activated, 'bad-prior': activated,
        'verified': '"$home/core-slot.sh" commit', 'committed': 'swapping=0\n'}
if os.name != 'nt':
    cuts['bad-mode'] = staged


def boot_after_cut(root, real, inode, mode, env):
    journal = real.parent / '.mt3600be-sing-box'
    previous, candidate = journal / 'previous', journal / 'candidate'
    if mode != 'committed':
        assert previous.stat().st_ino == inode and previous.read_bytes() == old
        if os.name != 'nt':
            assert journal.stat().st_uid == os.getuid() and journal.stat().st_mode & 0o777 == 0o700
    if cuts[mode] == staged:
        assert real.samefile(previous) and real.stat().st_nlink == 2 and candidate.read_bytes() == new
        if mode == 'partial':
            candidate.write_bytes(b'partial copy')
        elif mode == 'extra-link':
            os.link(candidate, root / 'foreign-link')
        else:
            journal.chmod(0o755)
    else:
        assert real.read_bytes() == new and not candidate.exists()
        if mode == 'owner-edit':
            real.write_bytes(b'owner replacement')
        elif mode == 'bad-prior':
            previous.write_bytes(b'invalid receipt')
    # The reboot has no access to installer scratch files, the old process or the package.
    for name in ('tmp', 'proc', 'personal'):
        (root / name).rename(root / ('lost-' + name))
    (root / 'gated').unlink(missing_ok=True)
    (root / 'events').write_bytes(b'')
    def disk():
        return {p.name: (p.stat().st_ino, p.read_bytes()) for p in (real, previous, candidate) if p.exists()}
    before = disk()
    for attempt in range(2):
        p = subprocess.run([bash, '-c', 'export PATH="$FIX/bin:$PATH"; exec sh ' + home + 'core-slot.sh recover'],
                           cwd=root, env=env, capture_output=True, timeout=30)
        if mode in ('owner-edit', 'bad-prior', 'extra-link', 'bad-mode'):
            assert p.returncode != 0 and not p.stdout and before == disk(), (mode, p)
        else:
            restored = attempt == 0 and mode in ('activated', 'verified')
            assert p.returncode == 0 and p.stdout.strip() == (b'restored' if restored else b''), (mode, p)
            expected = before[real.name] if mode == 'committed' else (inode, old)
            assert disk() == {real.name: expected} and real.stat().st_nlink == 1 and not journal.exists(), mode
        assert not (root / 'events').read_bytes(), mode


def exercise(root, fix, mode):
    def put(name, data):
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data if isinstance(data, bytes) else data.encode())
        path.chmod(0o755)
        return path

    def tool(name, body):
        put(name, '#!/bin/sh\nset -eu\n' + body + '\n')

    script = source
    if mode in cuts:
        anchor = cuts[mode]
        assert source.count(anchor) == 1
        script = source.replace(anchor, "exec sh -c 'exit 97'\n" + anchor)
    put('personal/core-update.sh', localize(fix, script))
    put(home + 'core-slot.sh', localize(fix, slot))
    initial = new if mode == 'current' else old
    if mode == 'unknown':
        initial += b'# owner build\n'
    real = put('usr/bin/sing-box', initial)
    put('personal/packages/sing-box', new if mode != 'corrupt' else b'#!/bin/sh\ntouch "$FIX/executed"\n')
    put('usr/bin/xray', 'unrelated core')
    put('etc/config/passwall2', 'owner settings\n')
    put('etc/mt3600be-routing/options.json', '{}\n')
    put('tmp/sysinfo/board_name', 'other\n' if mode == 'board' else 'glinet,gl-mt3600be\n')
    put('etc/version.build', '1205\n' if mode == 'build' else '1204\n')
    (root / 'lib/apk').mkdir(parents=True)
    put('proc/91/cmdline', f'sing-box\0run\0-c\0{fix}/{active}\0')
    for name in ('mt3600be-rule-tools', 'routing-rules-update'):
        put('tmp/' + name + '.lock', '')
    if mode == 'journal':
        put('usr/share/routing-rules/.pending/owner', 'pending')
    if mode != 'no-slot':
        put('usr/share/routing-rules/current/active-slot', 'a\n')
    put(active, '{}\n')
    put(home + 'launch.sh', '#!/bin/sh\nexit 99\n')
    put('events', '')
    put('live', 'new\n' if mode == 'current' else 'old\n')
    tool('bin/flock', 'echo "lock $2" >>"$FIX/events"; test "$MODE" != "lock$2"')
    tool('bin/pidof', 'test "$1" = sing-box && echo 91')
    tool('bin/uci', '''test "$*" = "-q get passwall2.@global_app[0].sing_box_file"
if [ "$MODE" = detached ]; then echo "$FIX/usr/bin/sing-box"
else echo "$FIX/usr/libexec/routing-rules/engine/launch.sh"; fi''')
    tool('bin/timeout', 'shift; exec "$@"')
    for name in ('sleep', 'sync', 'logger'):
        tool('bin/' + name, 'exit 0')
    tool(home + 'protect.sh', 'test "$1" = sync')
    tool(home + 'state.sh', '''case "$1" in
    integrity) test "$MODE" != mismatch;;
    quiet) test "$MODE" != pending;;
    *) exit 2;;
esac''')
    tool(home + 'entry-guard.sh', 'test "$1" = status && test "$MODE" != unprotected')
    tool(home + 'gate.sh', '''echo "gate $1" >>"$FIX/events"
case "$1" in
    check) if [ "$MODE" = edit ]; then echo edited >>"$FIX/etc/config/passwall2"; fi;;
    on) touch "$FIX/gated"; test "$MODE" != gate-fail;;
    off) rm -f "$FIX/gated";;
    *) exit 2;;
esac''')
    tool('etc/init.d/passwall2', '''test "$1" = restart && test -e "$FIX/gated" || exit 3
if cmp -s "$FIX/usr/bin/sing-box" "$FIX/personal/packages/sing-box"; then core=new; else core=old; fi
echo "restart $core" >>"$FIX/events"
echo down >"$FIX/live"
test "$MODE:$core" != restart:new
if [ "$MODE:$core" = stale:new ]; then image=xray; else image=sing-box; fi
ln -sfn "../../usr/bin/$image" "$FIX/proc/91/exe"
echo "$core" >"$FIX/live"''')
    tool(home + 'health.sh', '''live=$(cat "$FIX/live")
echo "health $live" >>"$FIX/events"
test "$live" != down && test "$MODE:$live" != health:new || exit 1
if [ "$MODE" = unconfirmed ] && [ -e "$FIX/gated" ]; then exit 1; fi''')

    # Preserve the real -ef test using a link in a disposable /proc tree.
    def snapshot():
        return {p.relative_to(root).as_posix(): p.read_bytes() for p in root.rglob('*')
                if p.is_file() and p.name not in ('live', 'events', 'exe')}

    before = snapshot()
    inode = real.stat().st_ino
    cmd = '''set -e
export PATH="$FIX/bin:$PATH"
ln -s ../../usr/bin/sing-box proc/91/exe
exec sh personal/core-update.sh'''
    env = dict(os.environ, FIX=fix, MODE=mode, MSYS='winsymlinks:sys', LC_ALL='C')
    result = subprocess.run([bash, '-c', cmd], cwd=root, env=env, capture_output=True, timeout=60)
    trace = (root / 'events').read_text().splitlines()
    detail = (mode, trace, result.returncode, result.stdout, result.stderr)
    if mode in cuts:
        assert result.returncode == 97, detail
        assert ('health new' in trace) == (mode in ('verified', 'committed')), detail
        return boot_after_cut(root, real, inode, mode, env)
    assert (result.returncode == 0) == (mode in ('normal', 'current')), detail
    locks = ['lock 9', 'lock 7', 'lock 8']
    if mode in ('board', 'build'):
        locks = []
        assert not trace, detail
    elif mode.startswith('lock'):
        locks = locks[:locks.index('lock ' + mode[-1]) + 1]
    assert trace[:len(locks)] == locks, detail
    calls = trace[len(locks):]
    if mode == 'normal':
        assert calls == ['health old', 'check 1.14.11', 'gate check', 'gate on',
                         'restart new', 'health new', 'gate off'], detail
        before['usr/bin/sing-box'] = new
    elif mode in ('restart', 'health', 'stale', 'unconfirmed'):
        assert calls[:5] == ['health old', 'check 1.14.11', 'gate check', 'gate on', 'restart new'], detail
        assert [e for e in calls if e.startswith('restart')] == ['restart new', 'restart old'], detail
        assert ('health new' in calls) == (mode in ('health', 'unconfirmed')), detail
        if mode != 'unconfirmed':
            assert calls[-3:] == ['restart old', 'health old', 'gate off'], detail
    else:
        assert real.stat().st_ino == inode and not any(e.startswith('restart') for e in calls), detail
        if mode == 'current':
            assert calls == ['health new'], detail
        if mode in ('detached', 'no-slot'):
            assert not calls, detail
        if mode == 'preflight':
            assert calls == ['health old', 'check 1.14.11'], detail
        if mode == 'gate-fail':
            assert calls[-2:] == ['gate on', 'gate off'], detail
        else:
            assert 'gate on' not in calls, detail
        if mode == 'edit':
            before['etc/config/passwall2'] += b'edited\n'

    assert (root / 'live').read_text().strip() == ('new' if mode in ('normal', 'current') else 'old'), detail
    assert not list((root / 'tmp').glob('mt-core.*')), detail
    assert (root/'tmp/mt3600be-core-hold').exists() == (mode == 'unconfirmed'), detail
    assert not (real.parent / '.mt3600be-sing-box').exists(), detail
    assert real.stat().st_nlink == 1, detail
    if mode != 'normal':
        assert real.stat().st_ino == inode, detail
    after = snapshot()
    if mode == 'unconfirmed':
        assert 'gate off' not in calls and real.read_bytes() == old, detail
        assert after.pop('gated') == b''
    assert after == before, (detail, set(after) ^ set(before))


cases = ('normal', 'current', 'board', 'build', 'corrupt', 'unknown', 'preflight', 'lock9', 'lock7', 'lock8',
         'pending', 'journal', 'unprotected', 'mismatch', 'detached', 'no-slot', 'edit', 'gate-fail', 'restart',
         'health', 'stale', 'unconfirmed')
with tempfile.TemporaryDirectory() as work:
    prefix = subprocess.check_output([bash, '-c', 'pwd -P'], cwd=work, text=True).strip()
    for case in (*cases, *cuts):
        exercise(Path(work) / case, prefix + '/' + case, case)
print(f'PASS {len(cases)} pinned core update cases and {len(cuts)} interrupted transactions')
