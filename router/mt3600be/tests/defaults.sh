#!/usr/bin/env bash
# Run on the disposable ARM64 Actions VM after firmware-install-test.sh.
set -Eeuo pipefail
stage="argument checks"
trap 'rc=$?; printf "::error::Defaults test failed at line %d, status %d, stage [%s], command [%s]\n" "$LINENO" "$rc" "$stage" "$BASH_COMMAND" >&2; exit "$rc"' ERR
fail() { printf '::error::%s: %s\n' "$stage" "$*" >&2; exit 1; }
[[ $(uname -m) == aarch64 && $(id -u) == 0 && ${GITHUB_ACTIONS:-} == true ]] || fail "requires the disposable ARM64 Actions VM"
if [[ $# == 1 ]]; then
    root=$(realpath -e -- "$1")
    [[ "$root" != / && -f "$root/tmp/personal-ci/add-calls" && -f "$root/tmp/personal/install.sh" ]] || fail "missing staged installation"
    # Record all three namespaces explicitly so a failed sandbox cannot run the test.
    exec unshare --mount --propagation private --net --pid --fork --kill-child \
        bash "$0" --inside "$root" "$(readlink /proc/self/ns/mnt)" "$(readlink /proc/self/ns/net)" "$(readlink /proc/self/ns/pid)"
fi
[[ $# == 5 && $1 == --inside ]] || fail "unexpected arguments"
root=$2
[[ "$(readlink /proc/self/ns/mnt)" != "$3" && "$(readlink /proc/self/ns/net)" != "$4" && "$(readlink /proc/self/ns/pid)" != "$5" ]] || fail "namespace isolation is missing"
stage="isolated kernel views"
for dir in proc sys dev; do
    [[ -d "$root/$dir" && ! -L "$root/$dir" && $(realpath -e -- "$root/$dir") == "$root/$dir" ]] || fail "unexpected $dir mount point"
done
mount -t proc -o ro,nosuid,nodev,noexec proc "$root/proc"
mount -t tmpfs -o nosuid,nodev,noexec,size=1m tmpfs "$root/sys"
mount -t tmpfs -o nosuid,noexec,size=1m tmpfs "$root/dev"
# Expose only harmless character devices. The MAC is a locally administered test value.
mknod -m 666 "$root/dev/null" c 1 3
mknod -m 444 "$root/dev/urandom" c 1 9
mkdir -p "$root/sys/class/net/eth0"
printf '02:00:00:00:00:01\n' > "$root/sys/class/net/eth0/address"
mount -o remount,ro,nosuid,nodev,noexec "$root/sys"
[[ $(ip -o link show | wc -l) -eq 1 ]] || fail "unexpected network interfaces in the new network namespace"
ip link set lo up
target() (
    # Drop the capability bounding set before starting firmware code. capsh
    # itself retains its current capability for chroot(), then exec loses it.
    cd -- "$root"
    exec capsh --drop=all --chroot="$root" --shell=/bin/sh -- -c \
        'exec /bin/busybox env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root "$@"' firmware "$@"
)
target /bin/sh -ec '
    [ "$(cat /etc/version.build)" = 1204 ]
    [ "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be ]
    [ "$(awk "/^CapEff:/ {print \$2}" /proc/self/status)" = 0000000000000000 ]
    [ ! -d /sys/class/block ] && [ ! -e /dev/mem ]
'
work=$(mktemp -d)
server=
cleanup() {
    if [[ -n "$server" ]]; then kill "$server" 2>/dev/null || :; wait "$server" 2>/dev/null || :; fi
    rm -f -- "$work/before" "$work/after" "$work/page" "$work/uhttpd.log"
    rmdir "$work"
}
trap cleanup EXIT
snapshot() {
    target /bin/sh -ec '
        for p in /etc/config/network /etc/config/firewall /etc/config/dhcp /etc/config/wireless \
            /etc/config/mwan3 /etc/config/multiwan /etc/config/glfan /etc/config/uhttpd \
            /etc/bistu_auth.conf /etc/init.d/bistu-auth /etc/resolv.conf /etc/hosts \
            /www/gl_home.html /etc/nginx/conf.d/gl.conf; do
            if [ -f "$p" ]; then sha256sum "$p"; else echo "absent $p"; fi
        done
    '
}
stage="campus configuration fixture"
# Signed rootfs snapshots may lack a network config until first boot. Install
# two committed sentinel sections before the defaults, preserving vendor items.
target /bin/sh -ec '
    for file in network firewall; do [ -f "/etc/config/$file" ] || : > "/etc/config/$file"; done
    if uci -q get network.ci_campus >/dev/null || uci -q get firewall.ci_campus >/dev/null; then exit 31; fi
    uci set network.ci_campus=interface
    uci set network.ci_campus.proto=static
    uci set network.ci_campus.ipaddr=192.0.2.10
    uci set network.ci_campus.netmask=255.255.255.0
    uci set firewall.ci_campus=zone
    uci set firewall.ci_campus.name=ci_campus
    uci add_list firewall.ci_campus.network=ci_campus
    uci commit network
    uci commit firewall
    if [ ! -e /etc/bistu_auth.conf ]; then printf "CAMPUS_INTERFACE=ci_campus\n" > /etc/bistu_auth.conf; fi
'
snapshot > "$work/before"
check_defaults() {
    local name=$1
    stage="real UCI default $name"
    target /bin/sh -ec 'test -s "/etc/uci-defaults/$1"; cd /etc/uci-defaults; /bin/sh "./$1"' run "$name"
}
check_defaults 30_luci-theme-argon
check_defaults luci-i18n-argon-config-zh-cn
stage="Argon UCI and translations"
target /bin/sh -ec '
    [ "$(uci -q get luci.themes.Argon)" = /luci-static/argon ] || exit 41
    [ "$(uci -q get luci.main.mediaurlbase)" = /luci-static/argon ] || exit 42
    [ "$(uci -q get "argon.@global[0].online_wallpaper")" = none ] || exit 43
    uci -q get luci.languages.zh_cn >/dev/null || exit 44
'
check_defaults luci-app-store
stage="iStore initialization and nonsecret local identity"
target /bin/sh -ec '
    expected=$(md5sum /sys/class/net/eth0/address); expected=${expected%% *}
    [ "$(jsonfilter -i /etc/.app_store.id -e "@.uid")" = "$expected" ] || exit 51
    [ "$(uci -q get istore.istore.super_arch)" = aarch64 ] || exit 52
    [ -d /lib/apk/meta ] && [ "$(readlink /tmp/run/istore-meta)" = /lib/apk ] || exit 53
    if ! command -v docker >/dev/null; then [ "$(uci -q get istore.istore.hide_docker)" = 1 ] || exit 54; fi
'
check_defaults 09-quickstart
check_defaults 50_luci-quickstart
check_defaults luci-i18n-quickstart-zh-cn
stage="QuickStart configuration and first-install autostart links"
target /bin/sh -ec '
    [ "$(uci -q get quickstart.main)" = quickstart ] || exit 61
    /etc/init.d/quickstart enable
    /etc/init.d/startdhns enable
    [ "$(readlink /etc/rc.d/S92quickstart)" = ../init.d/quickstart ] || exit 62
    [ "$(readlink /etc/rc.d/S93startdhns)" = ../init.d/startdhns ] || exit 63
    [ -x /usr/sbin/quickstart ] && [ -s /etc/hotplug.d/iface/21-startdhns ] || exit 64
    [ -x /www/cgi-bin/luci ] && [ -s /usr/share/luci/menu.d/luci-app-quickstart.json ] || exit 65
'
stage="compare network, firewall, DHCP, resolver, campus and GL settings"
snapshot > "$work/after"
diff -u "$work/before" "$work/after"

stage="serve real GL and LuCI files over isolated loopback"
# Use beta2 uhttpd with an explicit static document root on an unprivileged
# port; no host network, management session, CGI action or TLS cert is used.
target /usr/sbin/uhttpd -f -p 127.0.0.1:18081 -h /www >"$work/uhttpd.log" 2>&1 &
server=$!
fetch() {
    local path=$1 expected actual
    if ! curl -fsS --noproxy '*' --retry 5 --retry-connrefused --connect-timeout 2 --max-time 10 \
        "http://127.0.0.1:18081/$path" -o "$work/page"; then
        cat "$work/uhttpd.log" >&2
        fail "could not fetch $path"
    fi
    expected=$(target /bin/busybox sha256sum "/www/$path")
    actual=$(sha256sum "$work/page")
    [[ ${expected%% *} == "${actual%% *}" ]] || fail "HTTP content differs for $path"
    printf 'HTTP SHA-256 verified for /%s\n' "$path"
}
fetch gl_home.html
fetch luci-static/resources/view/argon-config.js
fetch luci-static/quickstart/index.js
printf '%s\n' 'PASS: real beta2 UCI defaults, fresh autostart registration, retained campus configuration and real static HTTP payloads in isolated namespaces.'
printf '%s\n' 'The test does not start procd, netifd, QuickStart DHCP handling, the radio, the captive portal or interactive browser login.'
