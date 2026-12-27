"""Offline admission through the scheduler, updater and Lua 5.1 publication validators."""
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

here = Path(__file__).resolve().parent
source = here.parent / 'personal/rules'
bash = 'C:/Program Files/Git/bin/bash.exe' if os.name == 'nt' else '/bin/bash'
native = ['cn-supplement.srs', 'education-direct.srs', 'catalog.json', 'policy.json', 'ads.srs']
core = native + ['geoip.dat', 'geosite.dat', 'SHA256SUMS', 'manifest.json', 'NOTICES.txt', 'ads.json',
                 'cn-supplement.json', 'education-direct.json', 'tag-index.json', 'platform-coverage.json',
                 'universities-coverage.json', 'universities-coverage.md']
feed = ['coverage.json', 'router.tar.gz', 'router-manifest.json', 'universities-coverage.md']
files = dict(core={n: n for n in core}, feed={n: n for n in feed},
             extensions={'index.json': 'extensions-index.json', 'clients.tar.gz': 'clients.tar.gz'})
for scope in ['feed', 'extensions']:
    for n in ['NOTICES.txt', 'SHA256SUMS']:
        files[scope][n] = scope + '-' + n
sums = {n: sha256(n.encode()).hexdigest() for group in files.values() for n in group.values()}
sums['subscriptions.html'] = 'a' * 64
suffix = '202612302200-' + sums['SHA256SUMS'][:12]
tag = 'rules-' + suffix
refs = dict(canonical=tag, commit='d' * 40, feed='feeds-' + suffix + '-' + '1' * 16,
            extensions='extensions-' + suffix + '-' + '2' * 16,
            feed_index_sha256='3' * 64, extensions_index_sha256=sums['extensions-index.json'])
receipt = dict(schema=1, refs=refs, files=files, sha256=sums)
native_receipt = tag + '\n' + ''.join(f'{sums[n]} {len(n)} {n}\n' for n in native)
pointer = 'releases/' + sha256(native_receipt.encode()).hexdigest()
pins = ' '.join([refs['feed'], refs['feed_index_sha256'], refs['extensions'], refs['extensions_index_sha256'],
                 sums['feed-SHA256SUMS'], sums['router-manifest.json'], sums['router.tar.gz']]) + '\n'


def metadata(raw):
    assets = [dict(name=n, state='uploaded', size=len(raw) if n == 'release.json' else len(n),
                   digest='sha256:' + h,
                   browser_download_url=f'https://github.com/Ghostdehole/routing-rules/releases/download/{tag}/{n}')
              for n, h in {**sums, 'release.json': sha256(raw).hexdigest()}.items()]
    return dict(tag_name=tag, target_commitish=refs['commit'], assets=assets, draft=False, prerelease=False,
                published_at='2026-12-31T00:10:00Z')


with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    path = subprocess.check_output([bash, '-c', 'pwd'], cwd=root, text=True).strip()
    if not re.fullmatch(r'/[\w./-]+', path) or path == '/':
        raise ValueError('Unsafe fixture root')
    tool = 'fs/usr/libexec/routing-rules/'
    store = 'fs/usr/share/routing-rules/'
    acl = 'fs/tmp/etc/passwall2/acl/acl_default.json'
    current = store + pointer + '/'
    ui = 'fs/www/luci-static/resources/pw2-platform/services.json'
    checkpoint = root / store / 'daily-state'

    def write(name, text):
        out = root / name
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(text.encode())
        out.chmod(0o700)

    def run(command, code=0, **env):
        result = subprocess.run([bash, '-c', 'export PATH="$FIX/bin:$PATH"; ' + command], cwd=root,
                                env=dict(os.environ, MSYS='winsymlinks:sys', FIX=path, PY=Path(sys.executable).as_posix(),
                                         LUA=(here / 'native_storage.py').as_posix(), **env),
                                capture_output=True, text=True, encoding='utf8', errors='replace', timeout=90)
        assert result.returncode == code, (command, env, result.returncode, result.stdout, result.stderr)
        return result.stdout

    def localize(name):
        return re.sub(r'(?<![\w./])/(?:tmp|etc|www|var|proc|usr/share|usr/libexec|usr/bin)(?=/|\b)',
                      lambda m: path + '/fs' + m[0], (source / name).read_text('utf8'))

    for name in ['check-scheduled.sh', 'update-release.sh', 'engine/journal.sh', 'engine/transaction.sh']:
        write(tool + name, localize(name))
    for name in ['release-helper.lua', 'engine/bundle.lua']:
        write(tool + name, (source / name).read_text('utf8'))
    write('fs/tmp/sysinfo/board_name', 'glinet,gl-mt3600be\n')
    write('fs/etc/crontabs/root', f'0 * * * * {path}/{tool}check-scheduled.sh daily\n')
    write('fs/etc/config/passwall2', 'unchanged')
    write(acl, 'ready')
    write('fs/tmp/etc/passwall2/nodesocks_default_local.json', '{}')
    write(current + 'release', native_receipt)
    write(current + 'active-slot', 'a\n')
    write(current + 'slot-a/pins', pins)
    write(current + 'slot-a/index.json', '{}')
    write(current + 'services.json', '[]')
    for name in native:
        write(current + name, name)
    (root / ui).parent.mkdir(parents=True)
    run(f'cd {store} && ln -s {pointer} current && ln -s "$FIX/{store}current/services.json" "$FIX/{ui}"')
    write('bin/lua', r'''#!/bin/sh
case "$1:$2" in
    *release-helper.lua:manifest|*bundle.lua:receipt) exec "$PY" -B "$LUA" "$@";;
    *bundle.lua:manifest|*:ads|*:test|*:references|*portable.lua:*) exit 0;;
    *:catalog) exit 47;; # Stop any attempted activation.
    *) exit 41;;
esac
''')
    write('bin/uci', r'''#!/bin/sh
case "$*" in
    *global*node) echo active;; *global*enabled) echo 1;;
    *active.type) echo sing-box;; *active.protocol) echo _shunt;; *active.shunt_group) echo CN;;
    *sing_box_file) echo "$FIX/fs/usr/libexec/routing-rules/engine/launch.sh";;
    *v2ray_location_asset) echo "$FIX/fs/usr/share/routing-rules/current";;
esac
''')
    write('bin/ucode', '''#!/bin/sh
case "$2" in *'rows=[]'*) printf '[]';; *'rows=json'*) exit 0;; *) echo 1080;; esac
''')
    write('bin/curl', r'''#!/bin/sh
case "$*" in
    *"--proxy socks5h://127.0.0.1:1080 --noproxy "*) route=proxy;;
    *"--noproxy *"*) route=direct;;
    *) exit 42;;
esac
while [ "$#" -gt 0 ] && [ "$1" != -o ];do shift;done
case "$3" in
    https://api.github.com/repos/Ghostdehole/routing-rules/releases/latest) file=$route; kind=meta;;
    https://github.com/Ghostdehole/routing-rules/releases/download/"$TAG"/release.json) file=release.json; kind=receipt;;
    *) exit 43;;
esac
echo "$route-$kind" >>"$FIX/log"
cp "$FIX/$file" "$2"
''')
    write(tool + 'engine/pack.sh', r'''#!/bin/sh
case "$1" in
    list) echo same;;
    fetch)
        cmp -s "$5" "$4/pins" || exit 45
        mkdir "$3" && cp "$4/index.json" "$3/" && echo "$FIX/same";;
    *) exit 44;;
esac
''')
    for name in ['engine/launch.sh', 'engine/prune.sh']:
        write(tool + name, '#!/bin/sh\nexit 0\n')
    write(tool + 'engine/state.sh', '#!/bin/sh\nif [ "$1" = integrity ];then exit 0;fi\n' + localize('engine/state.sh'))
    write('bin/flock', '#!/bin/sh\ntest "$2" != 8 || test "$BUSY" != 1\n')
    write('bin/pidof', '#!/bin/sh\necho 91\n')
    write('bin/logger', '#!/bin/sh\nexit 0\n')
    write('bin/date', '#!/bin/sh\nif [ "$1" = +%s ];then echo 1798696800;else exec /usr/bin/date "$@";fi\n')
    write('bin/sleep', '#!/bin/sh\necho "delay-$1" >>"$FIX/log"\n')
    write('fs/proc/91/cmdline', f'sing-box\0run\0-c\0{path}/{acl}\0')
    write('fs/usr/bin/sing-box', 'fixture')
    os.link(root / 'fs/usr/bin/sing-box', root / 'fs/proc/91/exe')
    raw = json.dumps(receipt)
    write('release.json', raw)
    write('proxy', json.dumps(metadata(raw.encode())))
    daily = 'sh ' + tool + 'check-scheduled.sh daily'
    update = 'sh ' + tool + 'update-release.sh update'
    after = '2026-12-30T22:53:00Z'
    window = dict(RR_RELEASE_AFTER=after, RR_RELEASE_BEFORE='2026-12-31T22:53:00Z', TAG=tag)

    def trace():
        return (root / 'log').read_text().splitlines()

    # The API may be temporarily incomplete on one route. Reject it before
    # committing to the route, then obtain the receipt for the accepted tag.
    for issue in ['ads.srs', 'release.json', 'router-manifest.json', 'size', 'tag', 'target']:
        meta = metadata(raw.encode())
        if issue == 'size':
            meta['assets'][0]['size'] += 0.1
        elif issue == 'tag':
            next(a for a in meta['assets'] if a['name'] == 'SHA256SUMS')['digest'] = 'sha256:' + '9' * 64
        elif issue == 'target':
            meta['target_commitish'] = 'main'
        else:
            meta['assets'] = [a for a in meta['assets'] if a['name'] != issue]
        write('direct', json.dumps(meta))
        write('log', '')
        run(daily, TAG=tag)
        assert trace() == ['direct-meta', 'proxy-meta', 'direct-receipt'], (issue, trace())
        assert checkpoint.read_text().strip() == after + ' ' + pointer
        checkpoint.unlink()

    write('proxy', (root / 'direct').read_text())
    write('log', '')
    run(daily, 1, TAG=tag)
    assert trace() == ['direct-meta', 'proxy-meta', 'delay-900'] * 2 + ['direct-meta', 'proxy-meta']
    assert not checkpoint.exists()
    write('log', '')
    run(daily, 1, TAG=tag, BUSY='1')
    assert trace() == ['delay-900', 'delay-900']
    run(update, 1, BUSY='1')

    # Even a checksum-consistent receipt cannot reassign a published asset.
    changed = json.loads(raw)
    changed['files']['core']['ads.srs'] = 'geoip.dat'
    bad = json.dumps(changed)
    write('direct', json.dumps(metadata(bad.encode())))
    write('release.json', bad)
    run(update, 75, **window)
    assert not checkpoint.exists()

    write('direct', json.dumps(metadata(raw.encode())))
    write('release.json', raw)
    write('fs/proc/91/cmdline', f'sing-box\0check\0-c\0{path}/{acl}\0')
    run(update, 47, **window)
    write('fs/proc/91/cmdline', f'sing-box\0run\0-c\0{path}/{acl}\0')
    (root / 'fs/proc/91/exe').unlink()
    write('fs/proc/91/exe', 'stale fixture')
    run(update, 47, **window)
    assert not checkpoint.exists()
    write('log', '')
    write('fs/tmp/rr2-mt3600be-gate', 'keep')
    for marker in ['pending', 'recovery']:
        name = 'fs/tmp/mt3600be-routing/apply.a1234567/' + marker
        write(name, '')
        run(update, 77, **window)
        (root / name).unlink()
    assert (root / 'fs/tmp/rr2-mt3600be-gate').read_text() == 'keep'
    assert not checkpoint.exists() and not trace()
    assert run(f'readlink {store}current').strip() == pointer
    assert (root / current / 'release').read_text() == native_receipt
    assert (root / 'fs/etc/config/passwall2').read_text() == 'unchanged'
    print('PASS publication admission, local proxy fallback, scheduled retry, service identity and recovery guard')
