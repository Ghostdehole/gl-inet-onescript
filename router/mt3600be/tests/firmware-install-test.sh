#!/usr/bin/env bash
# Run after firmware.sh has authenticated and unpacked the GL image and copied the release files.
set -euo pipefail
[[ $# == 1 && $(uname -m) == aarch64 && $(id -u) == 0 && ${GITHUB_ACTIONS:-} == true ]]
root=$(realpath -e -- "$1")
[[ "$root" != / && -f "$root/tmp/personal/install.sh" && ! -e "$root/tmp/personal-ci" ]]
target() {
    chroot "$root" /bin/busybox env -i PATH=/tmp/personal-ci/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root "$@"
}
[[ $(target /bin/cat /etc/version.build) == 1204 ]]
[[ $(target /bin/cat /tmp/sysinfo/board_name) == glinet,gl-mt3600be ]]
target /bin/sh -c 'mkdir -p /tmp/personal-ci/bin /tmp/.uci /var/lock /var/run'
# /etc/resolv.conf is an absolute symlink in the firmware. Use chroot for
# setup as well, so no firmware link is followed from the host namespace.
target /bin/sh -c 'rm -f /etc/resolv.conf && cat > /etc/resolv.conf' < /etc/resolv.conf
target /bin/sh -c 'cat > /tmp/personal-ci/bin/apk && chmod 755 /tmp/personal-ci/bin/apk' <<'SH'
#!/bin/sh
for arg do
    if [ "$arg" = add ]; then
        printf '%s\n' "$*" >> /tmp/personal-ci/add-calls
        exec /usr/bin/apk "$@" --no-scripts --no-commit-hooks
    fi
done
exec /usr/bin/apk "$@"
SH

# Exercise GL-only installation on an uninitialised LuCI instance. Package
# scripts are isolated, but the files, signatures, solver and database are real.
target /bin/sh -c '
    set -eu
    cd /tmp/personal/assets
    sha256sum -c SHA256SUMS
    mkdir -p /etc/config
    [ -e /etc/config/uhttpd ] || : > /etc/config/uhttpd
    uci -q get uhttpd.main >/dev/null || uci set uhttpd.main=uhttpd
    uci set uhttpd.main.inited=0
    uci set uhttpd.main.enabled=0
    uci commit uhttpd
'
run_component() {
    local action=$1 logfile
    logfile=$(mktemp)
    echo "::group::Official ARM64 beta2 · $action"
    if target /bin/sh /tmp/personal/install.sh "$action" 2>&1 | tee "$logfile"; then
        echo "::endgroup::"
        rm -f -- "$logfile"
    else
        echo "::endgroup::"
        if grep -Eiq 'untrusted|bad signature|UNTRUSTED signature|identity not trusted' "$logfile"; then
            echo "::error::$action failed APK signature/trust validation."
        elif grep -Eiq 'temporary error|network error|connection (timed out|refused|reset)|DNS|unreachable|certificate verify|TLS|HTTP error|403 Forbidden|404 Not Found' "$logfile"; then
            echo "::error::$action could not retrieve a signed repository or package. See the exact feed and error above."
        else
            echo "::error::$action failed in the real GL ARM64 package transaction. See apk output above."
        fi
        rm -f -- "$logfile"
        return 1
    fi
}
snapshot() {
    target /bin/sh -c '
        for f in /etc/config/network /etc/config/firewall /etc/config/glfan /etc/config/wireless /etc/config/dhcp \
            /etc/config/mwan3 /etc/config/multiwan /etc/bistu_auth.conf /etc/init.d/bistu-auth \
            /etc/nginx/conf.d/gl.conf /www/gl_home.html /etc/apk/repositories.d/distfeeds.list; do
            if [ -f "$f" ]; then sha256sum "$f"; else echo "absent $f"; fi
        done
    '
}
before=$(snapshot)
run_component glinjector
target /usr/bin/apk info -e 'glinjector=3.0.7-r9'
target /bin/sh /tmp/personal/gl-login-fix/install.sh check
run_component uninstall-gl-login-fix
[[ "$(snapshot)" == "$before" ]]
run_component gl-login-fix
run_component gl-login-fix
target /bin/sh /tmp/personal/gl-login-fix/install.sh check
run_component uninstall-gl-login-fix
[[ "$(snapshot)" == "$before" ]]
# Exercise a later, genuine offline local install with @passwall entries in apk world.
target /usr/bin/apk --no-network del --no-scripts --no-commit-hooks glinjector

# Install exactly the LuCI APKs embedded in the authenticated image, as GL's
# init_luci.sh does. Mark it initialised without starting rpcd/uhttpd on CI.
target /bin/sh -c '
    set -eu
    set --
    for d in /etc/luci_apks /etc/luci_ipks; do
        for f in "$d"/*.apk; do [ ! -f "$f" ] || set -- "$@" "$f"; done
    done
    [ "$#" -gt 0 ]
    apk --no-network --no-cache --repositories-file /dev/null --allow-untrusted add "$@"
    test -x /www/cgi-bin/luci
    apk info -e luci-compat
    uci set uhttpd.main.inited=1
    uci set uhttpd.main.enabled=1
    uci commit uhttpd
'
before=$(snapshot)
webcfg=$(target /bin/sh -c 'uci export uhttpd')
original_arch=$(target /bin/cat /etc/apk/arch)
# A second chroot has factory LuCI installed, no GlInjector package, and no
# owner configuration. Installing r10 there cannot influence the r9 tests.
clean=$(mktemp -d)
cp -a --reflink=auto "$root/." "$clean/"
bash "$(dirname "$0")/upstream-glinjector-firmware.sh" "$clean" clean
for action in argon istore quickstart passwall2 glinjector; do run_component "$action"; done
target /bin/sh -c '
    set -eu
    apk info -e luci-theme-argon=3.2.0-r1 luci-app-argon-config=3.2.0-r1 luci-i18n-argon-config-zh-cn=3.2.0-r1 \
        luci-app-store luci-app-quickstart luci-i18n-quickstart-zh-cn quickstart glinjector=3.0.7-r9 \
        luci-app-passwall2=26.12.1-r1 luci-i18n-passwall2-zh-cn=26.12.1 geoview=0.2.9-r1 sing-box
    /bin/sh /tmp/personal/quickstart-fix/install.sh check
    sing-box version | grep -F "sing-box version 1.14.7"
    xray version | grep -F "Xray 26.11.9"
    cd /usr/bin
    echo "53d791bb02b8d97f5b9a6ab73e790e17051387d76298764e854b9f465db62fa6  geoview" | sha256sum -c -
    echo "d2faf8de852beb22f24c3ff1880870d6fe8f5588807cd52e5426b463706b00fa  sing-box" | sha256sum -c -
    echo "c2d1e66a130556d32089adcf38202fcb6f9027e41fb456cc2cda9a5fabdc093a  xray" | sha256sum -c -
    test -s /www/luci-static/resources/view/argon-config.js || test -d /www/luci-static/argon
    test -x /bin/is-opkg
    test -s /etc/glinjector/core.js
    test -s /usr/lib/oui-httpd/rpc/glinjector
    test -s /etc/apk/keys/istore.pem
    grep -qx aarch64_generic /etc/apk/arch
'
while IFS= read -r arch; do [[ -z "$arch" ]] || target /bin/grep -Fxq "$arch" /etc/apk/arch; done <<<"$original_arch"
[[ "$(snapshot)" == "$before" && "$(target /bin/sh -c 'uci export uhttpd')" == "$webcfg" ]]
# A fresh install received the exact bundled core above. A pre-existing core
# built by the administrator with the same version must survive a retry.
target /bin/sh -c '
    set -eu
    mv /usr/bin/sing-box /usr/bin/sing-box.fixture-original
    printf "%s\n" "#!/bin/sh" "echo sing-box version 1.14.7" > /usr/bin/sing-box
    chmod 755 /usr/bin/sing-box
    sha256sum /usr/bin/sing-box > /tmp/personal-ci/preexisting-core.sha
'
run_component passwall2
target /bin/sh -c 'set -e; sha256sum -c /tmp/personal-ci/preexisting-core.sha; mv /usr/bin/sing-box.fixture-original /usr/bin/sing-box'
transactions=$(target /bin/cat /tmp/personal-ci/add-calls)
for action in glinjector argon istore quickstart passwall2 all; do run_component "$action"; done
[[ "$(target /bin/cat /tmp/personal-ci/add-calls)" == "$transactions" ]]
target /bin/sh -c '
    set -eu; generator=/usr/lib/lua/luci/passwall2/util_sing-box.lua
    echo "ef4ad2ff9655711a32fcf4447645a70ed474e3b2d512ac205980824e43584803  $generator" | sha256sum -c -
    /bin/sh /tmp/personal/install.sh uninstall-dns-fix
    echo "9420540bd390652905b19e684a7a0250848b51522737e297b72901db3a506dea  $generator" | sha256sum -c -
    feature=/usr/share/passwall2/mt3600be_default_cache.lua
    echo foreign-fixture > "$feature"
    if /bin/sh /tmp/personal/install.sh dns-fix; then exit 1; fi
    grep -Fxq foreign-fixture "$feature"
    test ! -e /usr/share/passwall2/mt3600be_dns.lua
    test ! -e /etc/mt3600be-pw2-dns
    echo "9420540bd390652905b19e684a7a0250848b51522737e297b72901db3a506dea  $generator" | sha256sum -c -
    rm "$feature"
    /bin/sh /tmp/personal/install.sh dns-fix
    cp -p "$generator" /tmp/personal-ci/dns-current.lua
    echo upgraded-generator-fixture > "$generator"
    /bin/sh /tmp/personal/personal/dns-kit.sh if-supported
    grep -Fxq upgraded-generator-fixture "$generator"
    if /bin/sh /tmp/personal/personal/dns-kit.sh install; then exit 1; fi
    mv /tmp/personal-ci/dns-current.lua "$generator"
    /bin/sh /tmp/personal/install.sh uninstall-rule-tools
    test ! -e /www/luci-static/resources/view/pw2-platform/catalog.js
    /bin/sh /tmp/personal/install.sh rule-tools
    cmp /tmp/personal/personal/rules/platform-catalog.js /www/luci-static/resources/view/pw2-platform/catalog.js
'
target /bin/sh -c 'mkdir -p /tmp/personal-ci/policy /tmp/personal-ci/conf /tmp/personal-ci/delta'
cat > "$root/tmp/personal-ci/conf/passwall2" <<'UCI'
config global 'settings'
        option node 'MyShunt'
config global_rules 'sources'
config nodes 'MyShunt'
        option protocol '_shunt'
        option shunt_group 'CN'
        option default_node 'TestNode'
config nodes 'TestNode'
        option protocol 'hysteria2'
config shunt_rules 'DirectFront'
        option group 'CN'
config shunt_rules 'ProxyFront'
        option group 'CN'
config shunt_rules 'CN'
        option group 'CN'
        option ip_list 'geoip:cn'
UCI
cat > "$root/tmp/personal-ci/policy/policy.json" <<'JSON'
[
 {"id":"PfLocalDirect","label":"Local","domains":["domain:direct.example"],"ips":[],"outbound":"direct","position":"before_world","rank":1},
 {"id":"PfYoutube","label":"Video","domains":["domain:video.example"],"ips":[],"outbound":"hy2","position":"before_proxyfront","rank":10},
 {"id":"PfDomainsWorld","label":"World","domains":["geosite:geolocation-!cn"],"ips":[],"outbound":"default","position":"before_cn","rank":100}
]
JSON
target /bin/sh -c '
    set -eu
    s=/tmp/personal-ci
    lua /usr/libexec/routing-rules/release-helper.lua config "$s/conf" "$s/delta" "$s/policy"
    test "$(uci -c "$s/conf" get passwall2.MyShunt.default_node)" = TestNode
    test "$(uci -c "$s/conf" get passwall2.MyShunt.PfLocalDirect)" = _direct
    test "$(uci -c "$s/conf" get passwall2.MyShunt.PfYoutube)" = _default
    test "$(uci -c "$s/conf" get passwall2.MyShunt.PfEduDirect)" = _direct
    test "$(uci -c "$s/conf" get passwall2.MyShunt.PfCnSupplement)" = _direct
'

# Native UCI must produce the same rule order and destinations on an upgrade
# as on a fresh install. Generate the catalogue in this disposable fixture.
python3 - "$root/tmp/personal-ci/policy" <<'PY'
import json, sys
from pathlib import Path
p = Path(sys.argv[1])
rows = json.loads((p / 'policy.json').read_text())
rows.append(dict(id='PfAdsSafe', label='Ads', domains=['rule-set:local:/usr/share/routing-rules/current/ads.srs'],
                 ips=[], outbound='reject', position='before_world', rank=2))
def fillers(prefix, count):
    return [dict(id=f'Pf{prefix}{i}', label=f'{prefix} {i}', domains=[f'full:{prefix.lower()}{i}.invalid'],
                 ips=[], outbound='default', position='before_proxyfront', rank=1000+i) for i in range(count)]
(p / 'policy.json').write_text(json.dumps(rows + fillers('Base', 45)))
(p / 'catalog.json').write_text(json.dumps(fillers('Optional', 710)))
PY
install -m 0644 "$(dirname "$0")/native-rule-upgrade.sh" "$root/tmp/personal-ci/native-rule-upgrade.sh"
target /bin/sh /tmp/personal-ci/native-rule-upgrade.sh /tmp/personal-ci /tmp/personal-ci/policy /usr/libexec/routing-rules/release-helper.lua

# Build the same menu before and after the backend starts, using LuCI's real
# Lua route loader. Keep the generated tree across the simulated transition.
menu_patch=/tmp/personal/quickstart-menu-fix/install.sh
controller=/usr/lib/lua/luci/controller/quickstart.lua
dispatcher=/usr/lib/lua/luci/dispatcher.lua
footer=/usr/share/ucode/luci/template/themes/argon/footer.ut
login_footer=/usr/share/ucode/luci/template/themes/argon/footer_login.ut
page_scripts=/usr/share/ucode/luci/template/themes/argon/page_scripts.ut
renderer=/www/luci-static/resources/menu-argon.js
sidebar=/www/luci-static/resources/mt3600be-quickstart-menu-v1.js
menu_test="$(dirname "$0")/quickstart-menu.lua"
target /bin/sh "$menu_patch" uninstall
before_menu=$(target sha256sum "$controller" "$page_scripts")
theme_files=$(target sha256sum "$footer" "$login_footer" "$renderer")
target /usr/bin/lua5.1 - original "$controller" "$dispatcher" < "$menu_test"
target /bin/sh "$menu_patch" install
target /bin/sh "$menu_patch" install
target /bin/sh "$menu_patch" check
[[ "$(target sha256sum "$footer" "$login_footer" "$renderer")" == "$theme_files" ]]
target /usr/bin/lua5.1 - patched "$controller" "$dispatcher" < "$menu_test"
target /bin/sh /usr/libexec/mt3600be-quickstart-menu/install.sh uninstall
[[ "$(target sha256sum "$controller" "$page_scripts")" == "$before_menu" ]]
[[ "$(target sha256sum "$footer" "$login_footer" "$renderer")" == "$theme_files" ]]
target /bin/sh -c 'test ! -e "$1"' sh "$sidebar"
target /bin/sh "$menu_patch" install

# Apply via the installed adapter using the firmware's real Lua/UCI/nixio
# libraries. No HTTP listener or procd service is started.
target /usr/bin/lua5.1 - <<'LUA'
local api = dofile("/usr/lib/oui-httpd/rpc/glinjector")
assert(type(api.get_config().json) == "string", "missing installed configuration")
-- The upstream empty configuration is '{}'. Mimic the first explicit Save
-- in the customization page by sending an actual user-selected style.
local cfg = '{"style":{"login":{"background":{"url":"/upload/bg_example.jpg"}},"system":{"wide_mode":true}},"misc":{},"navbar":{"buttons":[]}}'
api.set_config({json=cfg})
api.set_config({json=cfg})
assert(api.get_config().json == cfg)
local f = assert(io.open("/www/gl_home.html", "rb"))
local html = f:read("*a")
f:close()
local _, count = html:gsub('data%-glinjector="local"', "")
assert(count == 1, "expected one helper tag after repeated apply")
local js = assert(io.open("/www/js/glinjector-local.js", "rb"))
assert(js:read("*a"):find("JSON.parse", 1, true))
js:close()
LUA
upload_path=$(target /usr/bin/lua5.1 -e 'local api=dofile("/usr/lib/oui-httpd/rpc/glinjector"); print(api.prepare_upload({prefix="bg_home"}).path)')
[[ "$upload_path" =~ ^/var/run/glinjector_bg_home_([0-9]+_[0-9]+)\.upload$ ]]
upload_id=${BASH_REMATCH[1]}
chroot --userspec=nobody:nogroup "$root" /bin/sh -c 'cat /www/upload/bg_example.jpg > "$1"' sh "$upload_path"
target /usr/bin/lua5.1 - "$upload_id" <<'LUA'
local api = dofile("/usr/lib/oui-httpd/rpc/glinjector")
local result = api.upload_image({prefix = "bg_home", id = assert(arg[1])})
assert(result.path:find("/upload/glinjector-bg_home.jpg?v=", 1, true) == 1)
LUA
target /bin/busybox cmp /www/upload/bg_example.jpg /www/upload/glinjector-bg_home.jpg
target /bin/sh -c 'test ! -e "$1"' sh "$upload_path"
echo 'PASS: signed online feeds, QuickStart feed fix, PassWall2 + sing-box, repeat installation, retained firmware settings, real Lua adapter apply.'
echo 'The isolated apk shim disabled package and commit hooks. This check covers package resolution, installation, and the explicit UI apply, not live network/service restarts or browser rendering.'
