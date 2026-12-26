"""Rehearse entry repair and mount ownership. Linux can also exercise the kernel in a private namespace."""
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

engine = Path(__file__).resolve().parents[1] / 'personal/rules/engine'
bash = 'C:/Program Files/Git/bin/bash.exe' if os.name == 'nt' else '/bin/bash'
home = '/usr/libexec/routing-rules/engine'
stub = f'#!/bin/sh\n. {home}/launch-core.sh\n'.encode()

MOCK_MOUNT = r'''#!/bin/sh
set -eu
p="$FIX/usr/libexec/routing-rules/engine/launch.sh"
table="$FIX/proc/self/mountinfo"
if [ "$0" = "$FIX/bin/umount" ]; then
    test "$#" = 1 && test "$1" = "$p" || exit 91
    op=umount
else
    test "$#" = 4 && test "$1" = -o && test "$3" = "$p" && test "$4" = "$p" || exit 92
    op=$2
fi
printf '%s\n' "$op" >>"$FIX/calls"
[ "$op" != "$FAIL" ] || exit 1
if [ "$op" = remount,bind,ro ] && [ "$FAIL" = still-rw ]; then exit 0; fi
case "$op" in
    bind) echo "51 11 0:1 $p $p rw,relatime - overlay overlay rw" >>"$table";;
    remount,bind,ro) sed -i 's/^51 \(.*\) rw,relatime /51 \1 ro,relatime /' "$table";;
    umount) sed -i '/^51 /d' "$table";;
    *) exit 93;;
esac
'''

REAL = r'''
set -eu
export PATH="$FIX/bin:/usr/sbin:/usr/bin:/sbin:/bin"
child=$(readlink /proc/self/ns/mnt)
test -n "$child" && test "$child" != "$PARENT_NS" || exit 10
awk '/ (shared|master):[0-9]+ / {exit 1}' /proc/self/mountinfo
p="$FIX/usr/libexec/routing-rules/engine/launch.sh"
guard() { sh "$FIX/guard.sh" "$@"; }
guard on
guard on
guard status
awk -v p="$p" '$5==p {n++; if ($6 ~ /(^|,)ro(,|$)/) ro++} END {exit n!=1 || ro!=1}' /proc/self/mountinfo
mkdir "$FIX/uploads"
/bin/mount -t tmpfs -o size=1m,nodev,nosuid,noexec tmpfs "$FIX/uploads"
for src in "$FIX/update" "$FIX/uploads/update"; do
    echo replacement > "$src"
    if /bin/mv -f "$src" "$p" 2>/dev/null; then exit 11; fi
done
if (echo changed > "$p") 2>/dev/null; then exit 12; fi
if rm -f "$p" 2>/dev/null; then exit 13; fi
if chmod 600 "$p" 2>/dev/null; then exit 14; fi
cmp "$p" "$FIX/expected"
guard off
guard off
awk -v p="$p" '$5==p {exit 1}' /proc/self/mountinfo
echo writable > "$p"
'''

def fixture(root, real=False):
    fix = subprocess.check_output([bash, '-c', 'pwd -P'], cwd=root, text=True).strip()
    if not re.fullmatch(r'/[\w./-]+', fix) or fix == '/':
        raise ValueError('Unsafe temporary path')
    def write(name, content):
        path = root / name.lstrip('/')
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content if isinstance(content, bytes) else content.encode())
        path.chmod(0o755)
        return path

    # Only the private Linux child may see the kernel mount table and mount tools.
    paths = r'(?<![\w./])/(?:usr|etc|tmp' + ('' if real else r'|proc|bin/u?mount') + r')(?=/|\b)'
    def localize(data):
        return re.sub(paths, lambda m: fix + m[0], data.decode())
    guard = localize((engine / 'entry-guard.sh').read_bytes())
    allowed = {'/bin/sh'}
    if real:
        allowed.update(('/proc/self/mountinfo', '/bin/mount', '/bin/umount'))
    absolute = set(re.findall(r'(?<![\w./])/[a-zA-Z][\w./-]*', guard.replace(fix, 'FIX')))
    if absolute - allowed or 'home=' + fix + home + '\n' not in guard:
        raise ValueError(f'Unisolated guard paths: {absolute - allowed}')
    write('guard.sh', guard)
    entry = write(home + '/launch.sh', localize(stub))
    write('expected', entry.read_bytes())
    write(home + '/launch-core.sh', '#!/bin/sh\nexit 99\n')
    write('usr/bin/sing-box', '#!/bin/sh\ntouch "$FIX/executed"\n')
    digest = hashlib.sha256(entry.read_bytes()).hexdigest()
    write('etc/mt3600be-routing/files', f'{digest} {fix}{home}/launch.sh\n')
    write('bin/uci', '#!/bin/sh\ntest "$FAIL" != path && echo "$ENTRY" || echo /custom\n')
    write('bin/logger', '#!/bin/sh\nexit 0\n')
    write(home + '/state.sh', '''#!/bin/sh
test "$FAIL" != "$1" || exit 1
case "$1" in
    dependencies) if [ "$FAIL" = race ]; then echo edited >"$ENTRY"; fi;;
    integrity) cmp -s "$ENTRY" "$FIX/expected";;
    *) exit 2;;
esac
''')
    (root / 'tmp').mkdir()
    if not real:
        write('bin/flock', '#!/bin/sh\ntest "$FAIL" != busy\n')
        for cmd in ('mount', 'umount'):
            write('bin/' + cmd, MOCK_MOUNT)
        write('proc/self/mountinfo', '11 1 0:1 / / rw - overlay overlay rw\n')
        write('calls', '')
    return dict(os.environ, FIX=fix, ENTRY=fix + home + '/launch.sh', FAIL='', LC_ALL='C')

def simulate(root):
    env = fixture(root)
    entry = root / home[1:] / 'launch.sh'
    record = root / 'tmp/mt3600be-routing/entry.mount'
    table, calls = root / 'proc/self/mountinfo', root / 'calls'
    original, empty = entry.read_bytes(), table.read_bytes()
    def run(action, code=0, fail=''):
        p = subprocess.run([bash, '-c', 'export PATH="$FIX/bin:$PATH"; sh guard.sh "$1"', 'test', action],
                           cwd=root, env=dict(env, FAIL=fail), capture_output=True, timeout=30)
        assert p.returncode == code, (action, fail, p.returncode, p.stdout, p.stderr)
    run('status', 1)
    run('on')
    run('status')
    run('on')
    mounted, marker = table.read_bytes(), record.read_bytes()
    assert b' ro,relatime ' in mounted
    assert calls.read_text().splitlines() == ['bind', 'remount,bind,ro']
    # Retain the original marker: path alone cannot prove ownership.
    for foreign in (mounted.replace(b'51 11', b'52 11'), mounted.replace(b'0:1', b'0:2'),
                    mounted.replace(env['ENTRY'].encode(), b'/other', 1), mounted + mounted):
        table.write_bytes(foreign)
        for action in ('status', 'on', 'off'):
            run(action, 1)
        assert table.read_bytes() == foreign and record.read_bytes() == marker
    table.write_bytes(mounted)
    record.unlink()
    run('off', 1)
    record.write_bytes(marker + b'changed')
    run('off', 1)
    # An interrupted marker write and a failed identity lookup must not match.
    record.write_bytes(b'')
    moved = entry.rename(root / 'unavailable')
    run('off', 1)
    moved.rename(entry)
    assert calls.read_text().splitlines() == ['bind', 'remount,bind,ro']
    record.write_bytes(marker)
    run('off', 1, 'umount')
    run('status')
    # Interrupted after bind and ownership receipt, before the read-only remount.
    table.write_bytes(mounted.replace(b' ro,relatime ', b' rw,relatime '))
    run('status', 1)
    run('on')
    run('status')
    run('off')
    run('off')
    assert table.read_bytes() == empty and not record.exists()
    for fail, code in (('busy', 1), ('path', 1), ('integrity', 1), ('bind', 75),
                       ('remount,bind,ro', 75), ('still-rw', 75)):
        run('on', code, fail)
        assert table.read_bytes() == empty and not record.exists()
    table.unlink()  # Firmware chroot without mountinfo must not attempt a mount.
    previous = calls.read_bytes()
    entry.unlink()
    run('on', 1, 'dependencies')
    assert not entry.exists()
    run('on', 75)
    assert entry.read_bytes() == original
    run('off')
    entry.write_bytes((root / 'usr/bin/sing-box').read_bytes())
    run('replaced')
    run('on', 75)
    assert entry.read_bytes() == original and not (root / 'executed').exists()
    run('replaced', 1)
    if os.name != 'nt':
        entry.chmod(0o644)
        run('on', 75)
        assert entry.stat().st_mode & 0o777 == 0o755
        entry.unlink()
        entry.symlink_to(root / 'expected')
        run('on', 1)
        assert entry.is_symlink()
    entry.unlink()
    run('on', 1, 'race')
    run('on', 1)
    assert entry.read_bytes() == b'edited\n' and calls.read_bytes() == previous
    assert not list(entry.parent.glob('.entry.*'))
    print('PASS entry guard repair, interrupted bind, ownership checks and permission failures')

if __name__ == '__main__':
    if (engine / 'launch.sh').read_bytes() != stub:
        raise ValueError('The installed launcher must match the deterministic repair stub')
    with tempfile.TemporaryDirectory() as tmp:
        simulate(Path(tmp))
    isolate = ['unshare', '--mount', '--propagation', 'private', '--']
    if (sys.platform.startswith('linux') and shutil.which('unshare') and
            subprocess.run(isolate + ['true'], capture_output=True).returncode == 0):
        with tempfile.TemporaryDirectory() as tmp:
            env = fixture(Path(tmp), real=True)
            env['PARENT_NS'] = os.readlink('/proc/self/ns/mnt')
            subprocess.run(isolate + [bash, '-c', REAL], cwd=tmp, env=env, timeout=45, check=True)
        print('PASS private Linux namespace blocks write, rename, cross-filesystem move and unlink')
    elif '--require-real' in sys.argv:
        raise SystemExit('A private Linux mount namespace is required')
    else:
        print('SKIP kernel mount checks: private Linux mount namespace unavailable')
