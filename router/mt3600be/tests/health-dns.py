"""Exercise the DNS checks with shell stubs only, including the parallel barrier."""
from pathlib import Path
import os
import subprocess
import tempfile

engine = Path(__file__).resolve().parents[1] / 'personal/rules/engine'
source = (engine / 'health.sh').read_text('utf8')
checks = source[source.index('lookup() {'):source.index('# A cached DNS reply')]
shell = 'C:/Program Files/Git/bin/bash.exe' if os.name == 'nt' else '/bin/sh'

stub = r'''set -eu
here=fixture
checkmode=active
lua() { echo 1; }
dig() {
    case "$*" in
        *'2002 use-application-dns.net A') echo "status: $CANARY"; return ;;
        *'+timeout=8 '*'3053 www.qq.com A') key=adg ;;
        *'+timeout=8 '*'2005 weixin.qq.com A') key=lan ;;
        *'+timeout=11 '*'2002 example.org A') key=primary ;;
        *'+timeout=11 '*'2002 www.github.com A') key=backup ;;
        *) echo "unexpected dig $*" >&2; return 1 ;;
    esac
    : >"$key"
    # Serial execution must fail this test even with the same individual timeouts.
    n=0
    until [ -f adg ] && [ -f lan ] && [ -f primary ] && [ -f backup ]; do
        n=$((n+1)); [ "$n" -le 60 ] || return 1
        sleep 0.05
    done
    echo ";; ->>HEADER<<- opcode: QUERY, status: $RCODE, id: 1"
    echo 'www.example. 60 IN CNAME alias.example.'
    if [ "$FAIL" = "$key" ] || { [ "$FAIL" = both ] && [ "$key" != adg ] && [ "$key" != lan ]; }; then
        echo 'alias.example. 60 IN A 0.0.0.0'
    elif [ "$key" = adg ]; then
        for ip in $ADDRESSES; do echo "alias.example. 60 IN A $ip"; done
    else
        echo 'alias.example. 60 IN A 93.184.216.34'
    fi
    : >"$key.done"
    [ "$FAIL" != "exit-$key" ]
}
'''


def probe(expected, addresses='93.184.216.34', fail='', rcode='NOERROR', canary='NXDOMAIN'):
    env = dict(os.environ, ADDRESSES=addresses, FAIL=fail, RCODE=rcode, CANARY=canary, LC_ALL='C')
    with tempfile.TemporaryDirectory() as tmp:
        result = subprocess.run([shell, '-c', stub + checks], env=env, cwd=tmp,
                                capture_output=True, text=True, timeout=10)
        assert result.returncode == int(not expected), (addresses, fail, rcode, canary, result)
        assert not result.stderr, result.stderr
        if canary == 'NXDOMAIN':
            assert len(list(Path(tmp).glob('*.done'))) == 4


probe(True)
probe(True, '100.63.255.255 100.128.0.1 172.32.0.1 198.20.0.1')
for bad in ('', '0.0.0.0', '10.0.0.1', '100.64.0.1', '127.0.0.1', '169.254.1.2',
            '172.16.0.1', '192.168.0.1', '192.0.2.1', '198.18.0.1', '198.51.100.1',
            '203.0.113.1', '224.0.0.1', '255.255.255.255', '256.1.2.3', '1.2.3',
            '93.184.216.34 0.0.0.0'):
    probe(False, bad)
for failed in ('primary', 'backup'):
    probe(True, fail=failed)
for failed in ('adg', 'lan', 'exit-adg', 'exit-lan', 'both'):
    probe(False, fail=failed)
probe(False, rcode='SERVFAIL')
probe(False, rcode='NXDOMAIN')
probe(False, canary='NOERROR')
print('PASS parallel DNS health, A answer validation, canary and independent failures')
