#!/usr/bin/env bash
# Run after firmware.sh has authenticated and unpacked the GL image and copied the release files.
set -euo pipefail
[[ $# == 1 && $(uname -m) == aarch64 && $(id -u) == 0 && ${GITHUB_ACTIONS:-} == true ]]
root=$(realpath -e -- "$1")
[[ "$root" != / && -f "$root/tmp/personal/install.sh" && ! -e "$root/tmp/personal-ci" ]]
target() {
    unshare --pid --fork --kill-child chroot "$root" /bin/busybox env -i PATH=/tmp/personal-ci/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root "$@"
}
[[ $(target /bin/cat /etc/version.build) == 1204 ]]
[[ $(target /bin/cat /tmp/sysinfo/board_name) == glinet,gl-mt3600be ]]
[[ ! -L $root/dev && ! -L $root/dev/urandom ]]
[[ -e $root/dev/urandom ]] || mknod -m 666 "$root/dev/urandom" c 1 9
[[ -c $root/dev/urandom ]]
target /bin/sh -c 'mkdir -p /tmp/personal-ci/bin /tmp/.uci /var/lock /var/run'
# /etc/resolv.conf is an absolute symlink in the firmware. Use chroot for
# setup as well, so no firmware link is followed from the host namespace.
target /bin/sh -c 'rm -f /etc/resolv.conf && cat > /etc/resolv.conf' < /etc/resolv.conf
target /bin/sh -c 'cat > /tmp/personal-ci/bin/apk && chmod 755 /tmp/personal-ci/bin/apk' <<'SH'
#!/bin/sh
for arg do
    if [ "$arg" = add ]; then
        printf '%s\n' "$*" >> /tmp/personal-ci/add-calls
        case " $* " in *"/glinjector-3.0.7-r11.apk"*) exec /usr/bin/apk "$@";; esac
        /usr/bin/apk "$@" --no-scripts --no-commit-hooks || exit $?
        # Reproduce only the package's first-install config copy. Services and
        # unrelated script hooks remain disabled in this isolated chroot.
        case " $* " in
            *" --simulate "*|*" -s "*) exit 0 ;;
            *"/luci-app-passwall2-26.12.1-r1.apk"*)
                test -s /etc/config/passwall2 || cp /usr/share/passwall2/0_default_config /etc/config/passwall2 || exit 1 ;;
        esac
        exit 0
    fi
done
exec /usr/bin/apk "$@"
SH

# Start at factory settings and initialise LuCI through the vendor's embedded packages.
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
interrupted_apk() {
    # Require a successful simulation and exactly one matching transfer error
    # in the real transaction. Reject mixed errors and unfamiliar diagnostics.
    LC_ALL=C awk '
        /^OK: [0-9.]+ MiB in [0-9]+ packages$/ && step<2 {step=1; pkg=""; next}
        (step==1 || step==3) && /^\( *[0-9]+\/[0-9]+\) Installing [a-zA-Z0-9_.+-]+(@passwall)? \([a-zA-Z0-9_.+~-]+\)$/ {
            geo=($0 ~ / Installing v2ray-geo(ip|site)@passwall \([0-9][0-9.]*\)$/)
            pkg=$0; sub(/^.* Installing /,"",pkg); sub(/(@passwall)? \(/,"-",pkg); sub(/\)$/,"",pkg); next
        }
        # QuickStart can lose the stream during extraction. Require all three
        # diagnostics for the same package, then the installer rollback below.
        step==1 && pkg ~ /^quickstart-/ && $0=="ERROR: " pkg ": failed to extract usr/share/quickstart/manuf: Connection aborted" {
            aborted=1; step=6; next
        }
        (step==1 || step==6) && pkg!="" && $0=="ERROR: wget: exited with error 4" {step=2; next}
        # A signed PassWall Geo APK can disappear mid-download on a mirror.
        # Only this pair with a matching EOF can request a new firmware root.
        step==1 && geo && pkg!="" && $0=="ERROR: wget: exited with error 8" {step=2; next}
        step==2 && $0=="ERROR: " pkg (aborted ? ": Connection aborted" : ": unexpected end of file") {step=3; next}
        step==3 && /^1 error; [0-9.]+ MiB in [0-9]+ packages$/ {step=4; next}
        step==4 && !aborted && $0=="PassWall2 安装未完成，签名源已保留供重试。" {step=5; next}
        step==4 && aborted && $0=="quickstart 安装失败。" {step=7; next}
        step==7 && $0=="已恢复安装前的 APK 架构清单。" {step=5; next}
        {if (step>=2 || tolower($0) ~ /error:|warning:|failed|mismatch|校验失败|依赖求解失败/) bad=1; step=0}
        END {exit (bad || step!=5)}
    ' "$1"
}
run_component() {
    local action=$1 logfile
    local -a codes
    logfile=$(mktemp)
    echo "::group::Official ARM64 beta2 · $action"
    if target /bin/sh /tmp/personal/install.sh "$action" 2>&1 | tee "$logfile"; then
        echo "::endgroup::"
        rm -f -- "$logfile"
    else
        codes=("${PIPESTATUS[@]}")
        echo "::endgroup::"
        if grep -Eiq 'untrusted|bad signature|UNTRUSTED signature|identity not trusted' "$logfile"; then
            echo "::error::$action failed APK signature/trust validation."
        elif [[ $action == 1 && ${codes[0]} == 1 && ${codes[1]} == 0 ]] && interrupted_apk "$logfile"; then
            rm -f -- "$logfile"
            : > "$root/tmp/personal-ci/apk-interrupted"
            return 75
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
            /etc/apk/repositories.d/distfeeds.list; do
            if [ -f "$f" ]; then sha256sum "$f"; else echo "absent $f"; fi
        done
    '
}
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
# Use authentic old installers on copies; the all-install fixture stays fresh.
bash "$(dirname "$0")/upstream-glinjector-firmware.sh" "$root"
! target /usr/bin/apk info -e glinjector >/dev/null 2>&1 || exit 1
target sed '/cgi-bin/,/}/{/X-Frame-Options/d;}' /etc/nginx/conf.d/gl.conf > "$root/tmp/personal-ci/expected-gl.conf"
# Exercise menu 1 on the clean image. A retry must preserve an explicit
# all-reject choice from a previous installation, even after changing defaults.
target /bin/sh -ec 'test ! -e /etc/mt3600be-routing/options.json'
run_component 1
target /bin/sh -ec '
    options=/etc/mt3600be-routing/options.json
    cli=/usr/libexec/routing-rules/engine/options.lua
    test "$(lua "$cli" bits)" = 00101000200
    cp -p "$options" /tmp/personal-ci/factory-options
    lua "$cli" encode 00101000111 > "$options"
    cp -p "$options" /tmp/personal-ci/custom-options
'
echo 'Verified factory DNS policy after menu 1: CN direct, overseas proxy, other 853 proxy'
[[ "$(target /bin/sh /tmp/personal/glinjector-upstream/install.sh verify)" == active ]]
chroot --userspec=nobody:nogroup "$root" /bin/sh -ec '
    set -- /www/js/glinjector-[0-9]*.js
    test "$#" = 1 && head -c 1 /www/gl_home.html >/dev/null && head -c 1 "$1" >/dev/null
'
target /bin/busybox cmp /etc/nginx/conf.d/gl.conf /tmp/personal-ci/expected-gl.conf
target /bin/sh -ec 'mkdir -p /tmp/personal-ci/nginx/logs /var/log/nginx /var/lib/nginx'
cat > "$root/tmp/personal-ci/nginx/check.conf" <<'NGINX'
worker_processes 1;
error_log stderr notice;
pid /tmp/personal-ci/nginx/nginx.pid;
events { worker_connections 8; }
http { access_log off; server { listen 127.0.0.1:18087; include /etc/nginx/gl-conf.d/luci-fixed.conf; } }
NGINX
target nginx -t -p /tmp/personal-ci/nginx/ -c /tmp/personal-ci/nginx/check.conf
if [[ -n ${LUCI_BROWSER_FIXTURE:-} ]]; then
    install -m 0644 "$root/www/gl_home.html" "$LUCI_BROWSER_FIXTURE/gl-www/"
    install -m 0644 "$root"/www/js/glinjector-[0-9]*.js "$LUCI_BROWSER_FIXTURE/gl-www/js/"
fi
appearance=$(target /bin/sh -ec 'sha256sum /etc/config/glinjector /www/gl_home.html /www/js/glinjector-*.js /etc/nginx/conf.d/gl.conf')
target /bin/sh -c '
    set -eu
    apk info -e luci-theme-argon=3.2.0-r1 luci-app-argon-config=3.2.0-r1 luci-i18n-argon-config-zh-cn=3.2.0-r1 \
        luci-app-store luci-app-quickstart luci-i18n-quickstart-zh-cn quickstart glinjector=3.0.7-r11 \
        luci-app-passwall2=26.12.1-r1 luci-i18n-passwall2-zh-cn=26.12.1 geoview=0.2.9-r1 sing-box
    /bin/sh /tmp/personal/quickstart-fix/install.sh check
    sing-box version | grep -Fx "sing-box version 1.14.11"
    xray version | grep -F "Xray 26.11.9"
    cd /usr/bin
    echo "53d791bb02b8d97f5b9a6ab73e790e17051387d76298764e854b9f465db62fa6  geoview" | sha256sum -c -
    echo "64063d770d2d366090b59e7f66b80f4c30c8f63b7e6a17620ccfe3723972ba74  sing-box" | sha256sum -c -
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
    printf "%s\n" "#!/bin/sh" "echo sing-box version 1.14.11" > /usr/bin/sing-box
    chmod 755 /usr/bin/sing-box
    sha256sum /usr/bin/sing-box > /tmp/personal-ci/preexisting-core.sha
'
run_component passwall2
target /bin/sh -c 'set -e; sha256sum -c /tmp/personal-ci/preexisting-core.sha; mv /usr/bin/sing-box.fixture-original /usr/bin/sing-box'
transactions=$(target /bin/cat /tmp/personal-ci/add-calls)
for action in glinjector glinjector-upstream argon istore quickstart passwall2 all; do run_component "$action"; done
target /bin/sh -ec '
    options=/etc/mt3600be-routing/options.json
    cmp /tmp/personal-ci/custom-options "$options"
    mv /tmp/personal-ci/factory-options "$options"
    test "$(lua /usr/libexec/routing-rules/engine/options.lua bits)" = 00101000200
'
echo 'Verified saved encrypted DNS choices survived a full reinstall'
[[ "$(target /bin/cat /tmp/personal-ci/add-calls)" == "$transactions" ]]
[[ "$(target /bin/sh -ec 'sha256sum /etc/config/glinjector /www/gl_home.html /www/js/glinjector-*.js /etc/nginx/conf.d/gl.conf')" == "$appearance" ]]
[[ "$(target /bin/sh /tmp/personal/glinjector-upstream/install.sh verify)" == active ]]
target /bin/sh -c 'cat > /tmp/personal-ci/old-hooks.awk' < "${DNS_HISTORY:?missing v1.4.2}"
target /bin/sh -c 'echo "9420540bd390652905b19e684a7a0250848b51522737e297b72901db3a506dea  /usr/lib/lua/luci/passwall2/util_sing-box.lua" | sha256sum -c -'
target lua - /usr/lib/lua/luci/passwall2/util_sing-box.lua < "$(dirname "$0")/native-generator.lua"
target /bin/sh -c '
    set -eux
    generator=/usr/lib/lua/luci/passwall2/util_sing-box.lua
    check_package(){
        echo "9420540bd390652905b19e684a7a0250848b51522737e297b72901db3a506dea  $generator" | sha256sum -c -
        echo "ff50c64057d331f20b91fe6ef427f26a1a1f473ded6c66740da81dfe03e444eb  /usr/share/passwall2/helper_dnsmasq.lua" | sha256sum -c -
    }
    v=/usr/libexec/routing-rules/engine
    # Ensure BusyBox in this firmware can perform the journal checks.
    mkdir -m 700 /tmp/personal-ci/slot
    test "$(ls -ldn /tmp/personal-ci/slot | cut -c1-10)" = drwx------
    test "$(id -u)" = 0
    echo initial >/tmp/personal-ci/slot/core
    ln /tmp/personal-ci/slot/core /tmp/personal-ci/slot/previous
    test /tmp/personal-ci/slot/core -ef /tmp/personal-ci/slot/previous
    echo next >/tmp/personal-ci/slot/candidate
    mv -f /tmp/personal-ci/slot/candidate /tmp/personal-ci/slot/core
    grep -Fxq initial /tmp/personal-ci/slot/previous
    path(){ uci -q get "passwall2.@global_app[0].sing_box_file" || echo default; }
    check_package
    test "$(path)" = "$v/launch.sh"
    test -z "$(uci changes passwall2)"
    grep -Fq "$v/launch.sh" /etc/config/passwall2
    "$v/state.sh" integrity
    "$v/launch.sh" version | grep -Fx "sing-box version 1.14.11"
    /usr/libexec/rpcd/mt3600be.routing list | grep -q submit
    test -s /www/luci-static/resources/view/mt3600be-routing/overview.js
    /bin/sh /tmp/personal/install.sh uninstall-dns-fix
    check_package
    test "$(path)" = "$(cat /etc/mt3600be-routing/prior-path)"
    # Recreate the legacy installed bytes inside this disposable chroot.
    mkdir -p /etc/mt3600be-pw2-dns
    cp "$generator" /etc/mt3600be-pw2-dns/upstream.lua
    awk -v cache=1 -f /tmp/personal-ci/old-hooks.awk /etc/mt3600be-pw2-dns/upstream.lua >"$generator"
    echo "ef4ad2ff9655711a32fcf4447645a70ed474e3b2d512ac205980824e43584803  $generator" | sha256sum -c -
    feature=/usr/share/passwall2/mt3600be_default_cache.lua
    echo foreign-fixture > "$feature"
    if /bin/sh /tmp/personal/install.sh dns-fix; then exit 1; fi
    grep -Fxq foreign-fixture "$feature"
    echo "ef4ad2ff9655711a32fcf4447645a70ed474e3b2d512ac205980824e43584803  $generator" | sha256sum -c -
    /bin/sh /tmp/personal/personal/dns-kit.sh if-supported
    echo "ef4ad2ff9655711a32fcf4447645a70ed474e3b2d512ac205980824e43584803  $generator" | sha256sum -c -
    grep -Fxq foreign-fixture "$feature"
    # The fixture, never the installer, restores the packaged vendor file.
    cp /etc/mt3600be-pw2-dns/upstream.lua "$generator"
    /bin/sh /tmp/personal/install.sh dns-fix
    check_package
    grep -Fxq foreign-fixture "$feature"
    rm -f "$feature"
    test ! -e /usr/share/passwall2/mt3600be_dns.lua
    test "$(path)" = "$v/launch.sh"
    /bin/sh /tmp/personal/install.sh routing-enhance | grep -q "无需重载"
    # A view-only upgrade must leave the active services and saved options alone.
    page=/tmp/personal/personal/rules/luci/overview.js
    cfg_before=$(sha256sum /etc/config/passwall2 /etc/mt3600be-routing/options.json)
    # A no-op or partial upgrade must repair older cache templates as well.
    /bin/sh /tmp/personal/view-cache-fix/install.sh uninstall
    /bin/sh /tmp/personal/personal/rule-tools.sh check
    test ! -e /usr/libexec/mt3600be-view-cache
    /bin/sh /tmp/personal/install.sh routing-enhance | grep -q "无需重载"
    /bin/sh /tmp/personal/view-cache-fix/install.sh check
    test "$cfg_before" = "$(sha256sum /etc/config/passwall2 /etc/mt3600be-routing/options.json)"
    cp "$page" /tmp/personal-ci/overview.js
    echo "// test view update" >> "$page"
    /bin/sh /tmp/personal/install.sh routing-enhance | grep -q "未重载 PassWall2"
    cmp "$page" /www/luci-static/resources/view/mt3600be-routing/overview.js
    mv /tmp/personal-ci/overview.js "$page"
    /bin/sh /tmp/personal/install.sh routing-enhance | grep -q "未重载 PassWall2"
    test "$cfg_before" = "$(sha256sum /etc/config/passwall2 /etc/mt3600be-routing/options.json)"
    "$v/state.sh" integrity
    cp "$v/launch.sh" /tmp/personal-ci/launch.sh
    chmod 644 "$v/launch.sh"
    if "$v/state.sh" integrity;then exit 1;fi
    /bin/sh /tmp/personal/install.sh routing-enhance
    test -x "$v/launch.sh"
    cmp /tmp/personal-ci/launch.sh "$v/launch.sh"
    # Reproduce the component updater moving an authentic ARM64 executable
    # onto a managed launcher. The chroot has no mountinfo. Model an older
    # installed core so the recovery cannot pass via a simple cmp.
    mv /usr/bin/sing-box /usr/bin/sing-box.fixture-original
    printf "%s\n" "#!/bin/sh" "echo sing-box version 1.14.9" > /usr/bin/sing-box
    chmod 755 /usr/bin/sing-box
    cp /tmp/personal/personal/packages/sing-box "$v/launch.sh"
    if "$v/state.sh" integrity;then exit 1;fi
    /bin/sh /tmp/personal/install.sh routing-enhance
    cmp /tmp/personal-ci/launch.sh "$v/launch.sh"
    "$v/launch.sh" version | grep -Fx "sing-box version 1.14.9"
    mv /usr/bin/sing-box.fixture-original /usr/bin/sing-box
    "$v/state.sh" integrity
    check_package
    test "$cfg_before" = "$(sha256sum /etc/config/passwall2 /etc/mt3600be-routing/options.json)"
    echo unexpected >"$v/launch.sh"
    if "$v/state.sh" integrity;then exit 1;fi
    if /bin/sh /tmp/personal/install.sh routing-enhance;then exit 1;fi
    cp /tmp/personal-ci/launch.sh "$v/launch.sh"
    cp -p "$generator" /tmp/personal-ci/dns-current.lua
    echo upgraded-generator-fixture > "$generator"
    /bin/sh /tmp/personal/personal/dns-kit.sh if-supported
    grep -Fxq upgraded-generator-fixture "$generator"
    if /bin/sh /tmp/personal/personal/dns-kit.sh install; then exit 1; fi
    mv /tmp/personal-ci/dns-current.lua "$generator"
    /bin/sh /tmp/personal/install.sh uninstall-rule-tools
    check_package
    set +x
    test ! -e /usr/libexec/rpcd/mt3600be.routing
    test ! -e /www/luci-static/resources/view/mt3600be-routing/overview.js
    test ! -e /www/luci-static/resources/view/pw2-platform/catalog.js
    /bin/sh /tmp/personal/install.sh rule-tools
    cmp /tmp/personal/personal/rules/luci/platform-catalog.js /www/luci-static/resources/view/pw2-platform/catalog.js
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
 {"id":"PfWechat","label":"WeChat","domains":["domain:wx.example"],"ips":[],"outbound":"direct","position":"before_world","rank":2},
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
                 ips=[], outbound='reject', position='before_world', rank=3))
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

# Exercise the installed r11 wallpaper validator in the vendor Lua runtime.
install -m 0644 "$(dirname "$0")/guarded-upload.lua" "$root/tmp/personal-ci/guarded-upload.lua"
target /usr/bin/lua5.1 /tmp/personal-ci/guarded-upload.lua /usr/libexec/glinjector/upload.lua /www/upload/bg_example.jpg
echo 'PASS: single complete installation activates r11. Repeat installs preserve its appearance and all protected settings.'
