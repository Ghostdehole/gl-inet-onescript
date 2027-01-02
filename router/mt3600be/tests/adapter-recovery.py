"""Offline ACL process checks and interrupted settings rollback. No live services."""
from pathlib import Path
import hashlib
import os
import re
import subprocess
import tempfile

engine = Path(__file__).resolve().parents[1] / 'personal/rules/engine'
bash = 'C:/Program Files/Git/bin/bash.exe' if os.name == 'nt' else '/bin/bash'
home = 'usr/libexec/routing-rules/engine/'
guard = 'tmp/mt3600be-routing/'
work = guard + 'apply.12345678/'
cfg = 'etc/config/passwall2'
opts = 'etc/mt3600be-routing/options.json'
acl = 'tmp/etc/passwall2/acl/acl_default.json'

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    fix = subprocess.check_output([bash, '-c', 'pwd -P'], cwd=root, text=True).strip()
    if not re.fullmatch(r'/[\w./-]+', fix) or fix == '/':
        raise ValueError('Unsafe test root')

    def write(name, data):
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data.encode())
        path.chmod(0o755)
        return path

    def tool(name, body):
        return write(name, '#!/bin/sh\nset -eu\n' + body + '\n')

    def local(name):
        text = (engine / name).read_text('utf8')
        text = re.sub(r'(?<![\w./])/(?:usr|etc|tmp|var|proc)(?=/|\b)', lambda m: fix + m[0], text)
        relative = text.replace(fix, 'FIX').replace('"/apply.', 'apply.').replace(']/s/', ']')
        paths = set(re.findall(r'(?<![\w./*?])/[a-zA-Z][\w./-]*', relative))
        if paths - {'/bin/sh', '/dev/null'} or fix + '/usr/libexec/routing-rules' not in text:
            raise ValueError(f'Unsafe script paths {paths}')
        return text

    def run(name, *args, mode='', code=0):
        command = 'export PATH="$FIX/bin:$FIX/usr/bin:$PATH"; exec sh "$@"'
        p = subprocess.run([bash, '-c', command, 'fixture', home + name, *args],
                           env=dict(os.environ, FIX=fix, MODE=mode, LC_ALL='C'),
                           cwd=root, text=True, encoding='utf8', capture_output=True, timeout=45)
        assert p.returncode == code, (name, args, mode, p.returncode, p.stdout, p.stderr)
        return p.stdout

    write(home + 'state.sh', local('state.sh'))
    write(home + 'health.sh', local('health.sh'))
    write('tmp/sysinfo/board_name', 'glinet,gl-mt3600be\n')
    write('etc/version.build', '1204\n')
    write('usr/share/routing-rules/current/active-slot', 'a\n')
    digest = hashlib.sha256(write(acl, '{}\n').read_bytes()).hexdigest()
    write(acl[:-5] + '_dnsmasq.conf', 'no-resolv\nserver=127.0.0.1#2002\n')
    write(guard + 'prepared', f'{digest}  {fix}/{acl}\n')
    write(cfg, 'original\n')
    write(opts, 'original\n')
    core = tool('usr/bin/sing-box', 'if [ "$1" = version ];then echo "sing-box version 1.14.11";fi')
    stale = write('old-core', core.read_text('utf8'))
    for name in ['flock', 'sleep', 'logger']:
        tool('bin/' + name, 'exit 0')
    tool('bin/timeout', 'shift;exec "$@"')
    tool('bin/pidof', 'test "$1" = sing-box;echo 91 92')
    tool('bin/uci', '''case "$*" in
    '-q changes passwall2') test "$MODE" != uci-error; if [ "$MODE" = dirty ];then echo changed;fi ;;
    *client_proxy) echo 1 ;;
    *localhost_proxy|*ipv6_tproxy) echo 0 ;;
    *tcp_proxy_way) echo tproxy ;;
    *sing_box_file) echo "$FIX/usr/libexec/routing-rules/engine/launch.sh" ;;
    *) exit 2 ;;
esac''')
    tool('bin/nft', '''case "$*" in
    *PSW2_MANGLE) echo "udp dport 443 tproxy ip to :2001";echo "tcp dport 443 tproxy ip to :2001" ;;
    *PSW2_DNS) echo "udp udp dport 53 redirect to :2005";echo "tcp tcp dport 53 redirect to :2005" ;;
    *) exit 2 ;;
esac''')
    tool('bin/ip', '''case "$*" in
    *route*) echo "local default dev lo scope host";;
    *rule*) echo "100: from all fwmark 0x50005732 lookup 999";;
    *) exit 2 ;;
esac''')
    tool('bin/lua', 'echo 0')
    tool('bin/dig', '''if [ "$MODE" = exits ];then rm -f "$FIX/proc/92/exe";fi
echo ';; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 1'
echo 'fixture.example. 60 IN A 93.184.216.34' ''')
    tool(home + 'dns-cache.sh', 'test "$1" = verify')
    tool(home + 'protect.sh', 'test "$1" != status')
    tool(home + 'gate.sh', 'echo "$1" >>"$FIX/events";test "$MODE" != gate-failed')
    tool('etc/init.d/passwall2', 'echo "$1" >>"$FIX/events";test "$MODE" != restart-failed')
    write('proc/91/cmdline', f'sing-box\0run\0-c\0{fix}/other.json\0')
    os.link(core, root / 'proc/91/exe')
    for cmd, binary, expected in [('check', core, 'inactive'), ('run', stale, 'inactive'),
                                  ('run', core, 'tproxy')]:
        write('proc/92/cmdline', f'{fix}/tmp/etc/passwall2/bin/sing-box\0{cmd}\0-c\0{fix}/{acl}\0')
        exe = root / 'proc/92/exe'
        exe.unlink(missing_ok=True)
        os.link(binary, exe)
        status = run('state.sh', 'info').splitlines()
        assert status[5] == expected and status[8] == 'idle', (cmd, binary, status)
        run('health.sh', code=int(expected == 'inactive'))
    run('health.sh', mode='exits', code=1)
    run('state.sh', 'quiet')
    for mode in ('dirty', 'uci-error'):
        run('state.sh', 'quiet', mode=mode, code=1)

    # Kill a recovery worker at the start of rollback, bypassing EXIT, then
    # run the watchdog again. No real signal or service manager is involved.
    control = local('control.sh')
    events = write('events', '')
    path = fix + '/' + work.rstrip('/')
    for name, contents in [('before', 'original'), ('before.json', 'original'), ('mode', 'trial'),
                           ('after.json', 'trial'), ('pending', '2147483647')]:
        write(work + name, contents + '\n')
    write(cfg, 'trial\n')
    write(opts, 'trial\n')
    tool(home + 'health.sh', 'echo verified >>"$FIX/events"')
    assert control.count('rollback(){') == 1
    write(home + 'control.sh', control.replace('rollback(){', "rollback(){\n    exec sh -c 'exit 97'"))
    run('control.sh', 'recover', path, code=97)
    assert (root / work / 'pending').is_file() and events.read_text().splitlines() == ['on']
    assert run('state.sh', 'info').splitlines()[8] == 'pending'
    write(home + 'control.sh', control)
    run('control.sh', 'redirect', code=77)
    assert events.read_text().splitlines() == ['on']
    run('control.sh', 'watch', path, mode='restart-failed', code=77)
    assert (root / work / 'recovery').is_file() and events.read_text().splitlines() == ['on', 'on', 'restart']
    assert run('state.sh', 'info').splitlines()[8] == 'pending'
    assert (root / cfg).read_text() == (root / opts).read_text() == 'original\n'
    run('control.sh', 'redirect', code=77)
    assert 'restored' in run('control.sh', 'recover', path)
    assert events.read_text().splitlines() == ['on', 'on', 'restart', 'on', 'restart', 'verified', 'off']
    assert not (root / work).exists()
    assert run('state.sh', 'info').splitlines()[8] == 'idle'
    assert 'restored' not in run('control.sh', 'recover', path)
    # A later edit of either file must stop the entire rollback before
    # rearming the transition guard, replacing files or starting services.
    for name, contents in [('before', 'original'), ('before.json', 'original'), ('mode', 'trial'),
                           ('after.json', 'trial'), ('pending', '2147483647')]:
        write(work + name, contents + '\n')
    events.write_bytes(b'')
    for current, options, mode in [('edited', 'trial', ''), ('trial', 'edited', ''),
                                   ('trial', 'trial', 'dirty'), ('trial', 'trial', 'uci-error')]:
        write(cfg, current + '\n')
        write(opts, options + '\n')
        run('control.sh', 'recover', path, mode=mode, code=77)
        assert not events.read_bytes() and (root / work / 'recovery').is_file()
        assert (root / cfg).read_text() == current + '\n' and (root / opts).read_text() == options + '\n'
    run('control.sh', 'recover', path, mode='gate-failed', code=78)
    assert events.read_text().splitlines() == ['on'] and (root / work / 'recovery').is_file()
    assert (root / cfg).read_text() == (root / opts).read_text() == 'trial\n'
    assert 'restored' in run('control.sh', 'recover', path)
    assert events.read_text().splitlines() == ['on', 'on', 'restart', 'verified', 'off']
    assert (root / cfg).read_text() == (root / opts).read_text() == 'original\n'
    print('PASS active ACL process identity, failed UCI reads and interrupted watchdog recovery')
