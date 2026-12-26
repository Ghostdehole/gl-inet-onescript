"""Exercise clock changes and distinct recovery outcomes with a disposable scheduler."""
from datetime import datetime,timezone
import subprocess,os,re,tempfile
from pathlib import Path
here=Path(__file__).resolve().parent
src=here.parent/'personal/rules/check-scheduled.sh'
bash='C:/Program Files/Git/bin/bash.exe' if os.name=='nt' else '/bin/bash'
base=int(datetime(2026,12,21,6,0,tzinfo=timezone.utc).timestamp())
with tempfile.TemporaryDirectory() as d:
    root=Path(d)
    (root/'fs/tmp/mt3600be-routing').mkdir(parents=True)
    path=subprocess.check_output([bash,'-c','pwd'],cwd=d,text=True).strip()
    def write(fname,data):
        f=root/fname
        f.parent.mkdir(parents=True,exist_ok=True)
        f.write_bytes(data.encode())
        f.chmod(0o755)
    def localize(file):
        return re.sub(r'(?<![\w./])/(?:tmp|etc|www|var|usr/share|usr/libexec|usr/bin)(?=/|\b)',lambda m:path+'/fs'+m[0],file.read_text('utf8'))
    tool='fs/usr/libexec/routing-rules/'
    write(tool+'check-scheduled.sh',localize(src))
    write(tool+'engine/init.sh',localize(src.parent/'engine/init.sh'))
    write(tool+'engine/protect.sh','#!/bin/sh\necho "$1" >>"$FIX/actions"\n')
    write(tool+'engine/entry-guard.sh','#!/bin/sh\necho "entry-$1" >>"$FIX/actions"\nexit 75\n')
    write(tool+'engine/core-slot.sh','#!/bin/sh\necho "core-$1" >>"$FIX/actions"\n')
    write('fs/etc/crontabs/root','0 * * * * '+path+'/'+tool+'check-scheduled.sh daily\n')
    write('bin/uci',r'''#!/bin/sh
case "$*" in
   *sing_box_file) echo "$FIX/fs/usr/libexec/routing-rules/engine/launch.sh";;
   *global*enabled) echo 1;;
   *global*node) echo active;;
   *active.type) echo sing-box;;
   *active.protocol) echo _shunt;;
   *active.shunt_group) echo CN;;
esac
''')
    write('bin/flock','#!/bin/sh\ntest ! -e "$FIX/locked" || { echo cron_skipped >> "$FIX/calls";exit 1; }\n')
    write('bin/logger','#!/bin/sh\nexit 0\n')
    write('bin/date','#!/bin/sh\nif [ "$1" = +%s ];then cat "$FIX/epoch";else exec /usr/bin/date "$@";fi\n')
    write('bin/ip','#!/bin/sh\necho "default via 192.0.2.1"\n')
    write('bin/pidof','#!/bin/sh\nexit 0\n')
    write('bin/sleep','#!/bin/sh\necho "$(( $(cat "$FIX/epoch") + $1 ))" > "$FIX/epoch"\n')
    write(tool+'engine/state.sh','#!/bin/sh\nexit 0\n')
    write(tool+'update-release.sh',r'''#!/bin/sh
echo "$1" >>"$FIX/actions"
if [ "$1" = recover-boot ];then exit 0;fi
now=$(cat "$FIX/epoch")
echo "$((now-ORIGIN)) $RR_RELEASE_AFTER $RR_RELEASE_BEFORE" >>"$FIX/calls"
if [ "$MODE" = cross ] && [ "$now" -lt "$ORIGIN" ];then
    echo "$ORIGIN" > "$FIX/epoch"
    echo 1 > "$FIX/locked"
    sh "$FIX/fs/usr/libexec/routing-rules/check-scheduled.sh" daily
    exit 75
fi
case "$MODE" in
    long) echo "$((now+360))" > "$FIX/epoch"; exit 75;;
    exact) echo "$((now+900))" > "$FIX/epoch"; exit 75;;
    late) echo "$((now+1100))" > "$FIX/epoch"; exit 75;;
    77|78|79) exit "$MODE";;
esac
exit 0
''')
    def run(mode,delta,cmd):
        write('calls','')
        (root/'locked').unlink(missing_ok=True)
        write('epoch',str(base+delta))
        task='. '+tool+'engine/init.sh; boot; wait' if cmd=='init' else 'sh '+tool+'check-scheduled.sh '+cmd
        p=subprocess.run([bash,'-c','export PATH="$FIX/bin:$PATH"; '+task],cwd=d,
                         env=dict(os.environ,MODE=mode,FIX=path,ORIGIN=str(base)),
                         capture_output=True,text=True,encoding='utf8',errors='replace',timeout=90)
        lines=(root/'calls').read_text().splitlines()
        expected=int(mode) if mode.isdecimal() else int(mode in ('long','exact','late'))
        assert p.returncode==expected,(mode,cmd,delta,p.returncode,lines,p.stderr)
        return lines
    assert run('short',-91,'boot')==['-1 2026-12-19T22:53:00Z 2026-12-20T22:53:00Z']
    assert run('short',-90,'boot')==['0 2026-12-20T22:53:00Z 2026-12-21T22:53:00Z']
    assert run('cross',-105,'boot')==['-15 2026-12-19T22:53:00Z 2026-12-20T22:53:00Z','cron_skipped','0 2026-12-20T22:53:00Z 2026-12-21T22:53:00Z']
    assert [int(r.split()[0]) for r in run('long',0,'daily')]==[0,900,1800]
    assert [int(r.split()[0]) for r in run('exact',0,'daily')]==[0,900,1800]
    assert [int(r.split()[0]) for r in run('late',0,'daily')]==[0,1800]
    for code,result in [('77','recovery'),('78','guard'),('79','restored')]:
        assert len(run(code,0,'daily'))==1
        assert (root/'fs/tmp/mt3600be-routing/scheduled').read_text().split()[1]==result
        assert not list((root/'fs/tmp/mt3600be-routing').glob('.scheduled.*'))
    # Recovery confirmation is independent of the daily schedule.
    write('fs/usr/share/routing-rules/paused','')
    write('fs/usr/share/routing-rules/.pending/owner','fixture')
    assert len(run('short',0,'boot'))==1
    assert (root/'fs/tmp/mt3600be-routing/scheduled').read_text().split()[1]=='restored'
    for code,result in [('77','recovery'),('78','guard')]:
        assert len(run(code,0,'boot'))==1
        assert (root/'fs/tmp/mt3600be-routing/scheduled').read_text().split()[1]==result
    write('actions','')
    assert len(run('short',0,'init'))==1
    assert (root/'actions').read_text().splitlines()==['entry-on','sync','recover-boot','confirm-boot']
    (root/'fs/usr/bin/.mt3600be-sing-box').mkdir(parents=True)
    write('actions','')
    run('short',0,'init')
    assert (root/'actions').read_text().splitlines()[:4]==['core-recover','entry-on','sync','recover-boot']
    print('PASS exact clock boundaries, overlapping boot, absolute retries and separate recovery states')
