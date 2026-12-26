"""Check the actual installer's RPC and cleanup branches against inert services."""
import os
from pathlib import Path
import re
import subprocess
import tempfile

from lupa.lua51 import LuaRuntime

here = Path(__file__).resolve().parents[1]
source = (here / 'personal/rule-tools.sh').read_text(encoding='utf8')
install = (here / 'install.sh').read_text(encoding='utf8')
engine = here / 'personal/rules/engine'
bash = 'C:/Program Files/Git/bin/bash.exe' if os.name == 'nt' else '/bin/bash'
assert install.index('/usr/share/routing-rules/.pending') < install.index('prepare_tagged_world\ncase ')
assert source.index('[ ! -e "$store/.pending" ]') < source.index('work=$(mktemp')
assert source.index('[ ! -e /tmp/rr2-mt3600be-gate ]') < source.index('work=$(mktemp')
assert source.index('release_gate || fail') < source.rindex('started=0')
for script in (source, install, (here/'personal/rules/update-release.sh').read_text('utf8'),
               (engine/'control.sh').read_text('utf8')):
    # Another tool must not drop the transition guard of an interrupted
    # core change when the process exits before releasing the slot.
    assert '/usr/bin/.mt3600be-sing-box' in script and '/tmp/mt3600be-core-hold' in script
assert source.index('plan - "$root/cron-added"') < source.index('plan - "$root/files"')
no_change = source.split('if [ ! -s "$work/plan" ];then', 1)[1].split('\nfi\n', 1)[0]
assert 'integrity && rpc_ready' in no_change and 'running active' in no_change

# Both production code paths (first install and reinstallation) check the version
# embedded in the selected RPC plugin. Installing the adapter does not by itself
# subscribe to a feed, so active=false is valid for a fresh installation.
rpc = source[source.index('rpc_ready(){'):source.index('release_gate(){')]
check = rpc.split("lua -e '", 1)[1].split("' 2>/dev/null", 1)[0]
version = re.search(r"version='([0-9.]+)',revision=", (engine / 'rpc.lua').read_text('utf8'))[1]
lua = LuaRuntime()
lua.execute('''
os.getenv=function() return expected end
os.exit=function(n) error('exit-'..n) end
io.read=function() return '' end
require=function() return {parse=function() return reply end} end
''')
lua.globals().expected = version
verify = lua.eval('function() return pcall(function() ' + check + ' end) end')
good = dict(version=version, revision='a'*24, intact=True, attached=True, active=False,
            pending=False, recoveryPending=False)
for change in ({}, {'active': True}, {'version':'0.1'}, {'intact':False}, {'attached':False},
               {'pending':True}, {'recoveryPending':True}, {'recoveryPending':None},
               {'revision':'z'*24}, {'revision':'9'*23}):
    lua.globals().reply = lua.table_from({**good, **change})
    verdict = verify()
    if isinstance(verdict, tuple):
        verdict = verdict[0]
    assert verdict == (not change or 'active' in change), change

with tempfile.TemporaryDirectory() as d:
    root = Path(d)
    (root / 'engine').mkdir()
    (root / 'engine/rpc.lua').write_bytes((engine / 'rpc.lua').read_bytes())

    def run(body, case):
        return subprocess.run([bash, '-eu', '-c', body], cwd=root,
                              env=dict(os.environ, MODE=case, VERSION=version),
                              capture_output=True, encoding='utf8', timeout=16)

    fixture = r'''
pkg=.
rpc_was_up=1
pidof(){ [ "$MODE" != lost ]; }
ubus(){ echo "$MODE"; }
lua(){ [ "$EXPECTED" = "$VERSION" ] && grep -qx good; }
sleep(){ :; }
''' + rpc + '\nrpc_ready\n'
    for case in ['good', 'lost', 'bad']:
        res = run(fixture, case)
        assert (res.returncode == 0) == (case == 'good'), (case, res.stderr)
    assert run(fixture.replace('rpc_was_up=1', 'rpc_was_up=0'), 'lost').returncode == 0

    # Inject an error after file replacement with empty install plan in a
    # disposable directory. Keep the real EXIT handler and gate release logic.
    cleanup = source[source.index('release_gate(){'):source.index('trap finish EXIT')]
    cleanup = cleanup.replace('/etc/init.d/mt3600be-routing', './init-stub')
    cleanup = cleanup.replace('/etc/init.d/passwall2', './pw-stub')
    fixture = r'''
work=./test-stage
mkdir -p "$work"
: >"$work/undo"
pkg=.
gated=1
started=1
entry_swap=0
moving=0
init_changed=0
reload=1
restart=0
refresh(){ [ "$MODE" != no_rpc ]; }
sh(){ echo "$*" >>attempted; [ "$MODE" != gate ]; }
''' + cleanup + '\ntrap finish EXIT\nexit 9\n'
    for case in ['good', 'no_rpc', 'gate']:
        (root/'attempted').write_bytes(b'')
        res = run(fixture, case)
        assert res.returncode != 0
        assert ('已恢复到安装前状态' in res.stderr) == (case == 'good'), (case, res.stderr)
        assert ('Recovery needs review' in res.stderr) == (case != 'good')
        assert len((root/'attempted').read_bytes().splitlines()) == {'good':1, 'gate':2, 'no_rpc':0}[case]
print('PASS: installer interrupted-update guard, live RPC identity and truthful recovery')
