"""Use only a temporary filesystem to rehearse migration, failures and retries."""
import os
from pathlib import Path
import subprocess
import tempfile

root=Path(__file__).resolve().parents[1]/'personal/rules'
sh=r'C:\Program Files\Git\bin\bash.exe' if os.name=='nt' else '/bin/bash'
with tempfile.TemporaryDirectory() as tmp:
    prefix=subprocess.check_output([sh,'-c','pwd'],cwd=tmp,text=True).strip()
    files=Path(tmp)
    (files/'layout.sh').write_text((root/'migrate-layout.sh').read_text('utf8'),encoding='utf8',newline='\n')
    def run(script,ok=True):
        r=subprocess.run([sh,'-eu','-c',intro+script],cwd=tmp,env=dict(os.environ,MSYS='winsymlinks:sys'),text=True,capture_output=True)
        assert (r.returncode==0)==ok,(r.returncode,r.stdout,r.stderr)
    intro=r'''
. ./layout.sh
root=$PWD/records
pkg=$PWD/pkg
work=$PWD/tmp
bin=$PWD/tools
store=$PWD/data
v=$bin/engine
prior_ui=$PWD/old-list
data=$PWD/list
fail(){ echo "$*" >&2; exit 2; }
regular(){ test -f "$1" && ! test -L "$1"; }
sha(){ sha256sum "$1" | cut -d' ' -f1; }
match(){ regular "$1" && test "$(sha "$1")" = "$2"; }
'''
    run(r'''
mkdir -p "$root" "$bin/v2" "$store/releases" "$work" "$pkg/engine"
printf '#!/bin/sh\nexit 0\n' >"$bin/v2/state.sh"
chmod +x "$bin/v2/state.sh"
cp "$bin/v2/state.sh" "$bin/v2/launch.sh"
for x in state.sh launch.sh;do
    echo "$(sha "$bin/v2/$x") $bin/v2/$x" >>"$root/files"
    echo "new $v/$x" >>"$work/files"
done
printf '#!/bin/sh\ntest "$1" = list && test -s "$3/index.json"\n' >"$pkg/engine/pack.sh"
for name in current previous;do
    echo "$name" >release
    p=releases/$(sha release)
    mkdir -p "$store/$p/v2-a"
    cp release "$store/$p/release"
    echo a >"$store/$p/v2-slot"
    echo ui >"$store/$p/catalog-v1.json"
    echo pinned >"$store/$p/v2-a/index.json"
    (cd "$store" && ln -s "$p" "$name")
done
ln -s "$store/current/catalog-v1.json" "$prior_ui"
layout_check
layout_start
test -s "$data" && test -s "$store/previous/slot-a/index.json"
layout_undo
test -s "$prior_ui"
test -s "$store/current/v2-slot"
test ! -e "$store/current/active-slot"
test -s "$store/previous/v2-a/index.json"
''')
    run('mkdir "$store/current/slot-a";layout_check',False)
    run('rmdir "$store/current/slot-a"; echo changed >>"$bin/v2/launch.sh"; layout_check',False)
    run('cp "$bin/v2/state.sh" "$bin/v2/launch.sh";layout_check; layout_start; layout_done\n'
        'test -s "$data"; test ! -e "$bin/v2"; test ! -L "$prior_ui"; test -s "$store/current/active-slot"')
print('PASS managed layout migration, original restore, target conflict and local edits')
