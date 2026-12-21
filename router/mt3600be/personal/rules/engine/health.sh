#!/bin/sh
set -eu
umask 077
d=/tmp/etc/passwall2/acl
cfg=$d/acl_default.json
here=/usr/libexec/routing-rules
checkmode=${1:-active}
store=/usr/share/routing-rules/current
case "$checkmode" in
    legacy) : ;;
    active)
        if [ ! -e "$store/active-slot" ] && [ ! -L "$store/active-slot" ] &&
           grep -Fxq "$(head -n1 "$store/release")" /etc/mt3600be-routing/legacy-releases;then
            checkmode=legacy
        fi ;;
    *) exit 1 ;;
esac
mode=$(uci -q get 'passwall2.@global_forwarding[0].tcp_proxy_way')
test "$(uci -q get 'passwall2.@global[0].client_proxy')" = 1
test "$(uci -q get 'passwall2.@global[0].localhost_proxy')" = 0
test "$(uci -q get 'passwall2.@global_forwarding[0].ipv6_tproxy')" = 0
found=0
for pid in $(pidof sing-box 2>/dev/null);do
    if tr '\000' '\n' <"/proc/$pid/cmdline" | grep -Fxq "$cfg";then found=1;fi
done
test "$found" = 1
lua "$here/release-helper.lua" test "$cfg" >/dev/null 2>&1
sing-box check -c "$cfg" >/dev/null 2>&1
grep -qx 'no-resolv' "$d/acl_default_dnsmasq.conf"
grep -qx 'server=127.0.0.1#2002' "$d/acl_default_dnsmasq.conf"
if [ "$checkmode" != legacy ]; then
    test -s /usr/share/routing-rules/current/active-slot
    "$here/engine/dns-cache.sh" verify
    test "$(uci -q get 'passwall2.@global_app[0].sing_box_file')" = "$here/engine/launch.sh"
    sha256sum -c /tmp/mt3600be-routing/prepared >/dev/null
    guard=$(lua "$here/engine/options.lua" get startup_guard)
    case "$guard" in
        1) "$here/engine/protect.sh" status ;;
        0) if "$here/engine/protect.sh" status;then exit 1;fi ;;
        *) exit 1 ;;
    esac
fi
test "$("$here/engine/state.sh" forwarding)" = "$mode"
lookup() {
    dig +tries=1 +timeout=8 +short @127.0.0.1 -p "$1" "$2" A 2>/dev/null |grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'
}
lookup 3053 www.qq.com
lookup 2005 weixin.qq.com
if [ "$checkmode" != legacy ]; then
    canary=$(lua "$here/engine/options.lua" get firefox_canary)
    if [ "$canary" = 1 ];then
        dig +tries=1 +timeout=3 +noall +comments @127.0.0.1 -p 2002 use-application-dns.net A |grep -q 'status: NXDOMAIN'
    fi
fi
lookup 2002 example.org || lookup 2002 www.github.com
echo "health OK: $mode, DNS, ADG, core, TCP/UDP, policy routing"
