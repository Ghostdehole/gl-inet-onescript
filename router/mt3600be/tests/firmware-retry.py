"""Exercise the CI retry boundary with inert package output, no chroot or network."""
import os
from pathlib import Path
import subprocess
import tempfile

here = Path(__file__).resolve().parent
bash = 'C:/Program Files/Git/bin/bash.exe' if os.name == 'nt' else '/bin/bash'
install = (here / 'firmware-install-test.sh').read_text('utf8')
firmware = (here / 'firmware.sh').read_text('utf8')
failure = """OK: 415.8 MiB in 723 packages
(1/9) Installing coreutils-base64 (9.9-r2)
(2/9) Installing coreutils-nohup (9.9-r2)
(3/9) Installing libyaml (0.2.5-r2)
(4/9) Installing lyaml (6.2.7-r2)
(5/9) Installing kmod-netlink-diag (6.12.94-r1)
(6/9) Installing sing-box@passwall (1.14.11-r1)
(7/9) Installing tcping@passwall (0.3-r1)
ERROR: wget: exited with error 4
ERROR: tcping-0.3-r1: unexpected end of file
(8/9) Installing v2ray-geoip@passwall (202612170015.1)
(9/9) Installing v2ray-geosite@passwall (202612212203.1)
1 error; 415.7 MiB in 722 packages
PassWall2 安装未完成，签名源已保留供重试。
"""
aborted = """OK: 334.7 MiB in 714 packages
(15/17) Installing quickstart (0.13.0-r1)
ERROR: quickstart-0.13.0-r1: failed to extract usr/share/quickstart/manuf: Connection aborted
ERROR: wget: exited with error 4
ERROR: quickstart-0.13.0-r1: Connection aborted
(16/17) Installing luci-app-quickstart (0.12.10-r1)
(17/17) Installing luci-i18n-quickstart-zh-cn (26.247.42887~c3af221)
1 error; 322.9 MiB in 713 packages
quickstart 安装失败。
已恢复安装前的 APK 架构清单。
"""

# Run the actual component pipeline and parent retry loop in separate shells.
child = '''set -euo pipefail
root=$1
[[ ! -e $root/tmp/personal-ci && ! -e $LUCI_BROWSER_FIXTURE/attempt ]]
mkdir -p "$root/tmp/personal-ci"
echo "$root" >>"$component/attempts"
echo "$root" >"$LUCI_BROWSER_FIXTURE/attempt"
if [[ $MODE == unrelated ]];then exit 75;fi
target() {
    if [[ -s "$component/log-$attempt" ]];then cat "$component/log-$attempt";return 1;fi
}
''' + install[install.index('interrupted_apk()'):install.index('snapshot()')] + '\nrun_component "$ACTION"\n'
parent = '''set -euo pipefail
export component=$PWD LUCI_BROWSER_FIXTURE=$PWD/published attempt
stage=$PWD/stage
mkdir "$stage"
firmware=fake sha=fake
curl(){ echo fetch >>"$component/downloads"; }
sha256sum(){
    if [[ $2 == - ]];then cat >/dev/null; [[ $MODE != checksum ]]
    else [[ $MODE:$attempt != archive:2 ]];fi
}
tar(){ :; }
python3(){ mkdir "$stage/release"; }
mknod(){ return 99; }
unsquashfs(){
    [[ ! -e $root ]]
    mkdir -p "$root/etc/apk" "$root/www" "$root/etc/nginx/conf.d" "$root/dev"
    touch "$root/etc/apk/arch" "$root/www/gl_home.html" "$root/etc/nginx/conf.d/gl.conf" "$root/dev/null"
}
chroot(){
    case "$*" in
        *--print-arch|*/etc/apk/arch) echo aarch64_cortex-a53;;
        */etc/version.build) echo 1204;;
        *install.sh\\ check) grep -qx glinet,gl-mt3600be "$root/tmp/sysinfo/board_name";;
    esac
}
''' + firmware[firmware.index('downloaded=false'):firmware.index('bash "$component/tests/defaults.sh"')]
parent += '\nfixture=$LUCI_BROWSER_FIXTURE\n' + firmware[firmware.index('    [[ ! -e $fixture_output'):firmware.rindex('\nfi')]


def check(log='', second='', *, mode='', action='1', count=1, code=1):
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        (root / 'tests').mkdir()
        (root / 'tests/firmware-install-test.sh').write_bytes(child.encode())
        (root / 'log-1').write_bytes(log.encode())
        (root / 'log-2').write_bytes(second.encode())
        result = subprocess.run([bash, '-c', parent], cwd=root, capture_output=True, timeout=25, stdin=subprocess.DEVNULL,
                                env=dict(os.environ, MODE=mode, ACTION=action))
        detail = mode, action, log, result
        assert result.returncode == code, detail
        assert (root / 'downloads').read_text().splitlines() == ['fetch'], detail
        attempts = (root / 'attempts').read_text().splitlines() if (root / 'attempts').exists() else []
        assert len(attempts) == len(set(attempts)) == count, detail
        retried = count == 2 or mode == 'archive'
        assert result.stdout.count(b'::warning::') == int(retried), detail
        assert len(list((root / 'stage').glob('root-*'))) == count + int(mode == 'archive'), detail
        assert (root / 'published').exists() == (code == 0), detail
        if code == 0:
            assert (root / 'published/attempt').read_text().strip() == attempts[-1], detail


geo = """OK: 415.8 MiB in 723 packages
(7/9) Installing tcping@passwall (0.3-r1)
(8/9) Installing v2ray-geoip@passwall (202612240016.1)
ERROR: wget: exited with error 8
ERROR: v2ray-geoip-202612240016.1: unexpected end of file
(9/9) Installing v2ray-geosite@passwall (202612252203.1)
1 error; 400.6 MiB in 722 packages
PassWall2 安装未完成，签名源已保留供重试。
"""
check(geo, count=2, code=0)
check(geo.replace('geoip', 'geosite'), count=2, code=0)
check(geo, geo, count=2, code=75)
check(geo, 'ERROR: bad signature\n', count=2)
check(geo.replace('geoip@passwall', 'geoip'))
check(geo.replace('geoip-202612240016.1:', 'geoip-202612240016.2:'))
check(geo.replace('unexpected end of file', 'checksum mismatch'))
check(geo.replace('error 8', 'error 5'))
check(geo.replace('1 error;', '2 errors;'))
check(geo.split('\n', 1)[1])
check('WARNING: bad signature\n' + geo)
check(geo, action='passwall2')
check(code=0)
check(failure, count=2, code=0)
check(failure, failure, count=2, code=75)
check(failure, 'ERROR: bad signature\n', count=2)
check(mode='unrelated', code=75)
check(mode='checksum', count=0)
check(failure, mode='archive')
check(failure, action='passwall2')
for issue in ('bad signature', 'checksum mismatch', 'unable to select packages', 'unknown failure'):
    check('ERROR: ' + issue + '\n' + failure)
check(failure.replace('tcping-0.3-r1:', 'other-0.3-r1:'))
check(failure.replace('error 4', 'error 8'))
check(failure.replace('1 error;', '2 errors;'))
check('sha256sum: checksum mismatch\n' + failure)
check(failure.replace('ERROR: wget: exited with error 4\n', ''))
check(failure + 'unrecognized trailing failure\n')
check(aborted, count=2, code=0)
check(aborted, failure, count=2, code=75)
check(failure, aborted, count=2, code=75)
check(aborted, 'ERROR: bad signature\n', count=2)
check(aborted.replace('manuf: Connection aborted','manuf: Permission denied'))
check(aborted.replace('quickstart-0.13.0-r1: Connection','other-0.13.0-r1: Connection'))
check(aborted.replace('error 4', 'error 8'))
check(aborted.replace('已恢复安装前的 APK 架构清单。\n',''))
check(aborted.replace('usr/share/quickstart/manuf','etc/config/quickstart'))
check(aborted.replace('ERROR: wget: exited with error 4\n',''))
check('ERROR: checksum mismatch\n' + aborted)
check(aborted + 'WARNING: errors remain\n')
print('PASS single clean firmware retry for matching wget 4 or signed-feed Geo wget 8 truncation')
