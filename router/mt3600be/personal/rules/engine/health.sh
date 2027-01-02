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
"$here/engine/state.sh" running
lua "$here/release-helper.lua" test "$cfg" >/dev/null 2>&1
/usr/bin/sing-box check -c "$cfg" >/dev/null 2>&1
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
    reply=$(dig +tries=1 "+timeout=$3" +noall +comments +answer @127.0.0.1 -p "$1" "$2" A 2>/dev/null) || return 1
    # These are public sites. A CNAME alone or any sinkhole A record is a failure.
    printf '%s\n' "$reply" | awk '
        /^;; .*status: NOERROR,/ { ok=1 }
        $3=="IN" && $4=="A" {
            seen=1
            if (NF!=5 || split($5,ip,/[.]/)!=4) bad=1
            for (i=1;i<=4;i++)
                if (ip[i]!~/^(0|[1-9][0-9]?[0-9]?)$/ || ip[i]+0>255) bad=1
            a=ip[1]+0; b=ip[2]+0; c=ip[3]+0
            if (a==0 || a==10 || a==127 || a>=224 || (a==100 && b>=64 && b<=127) ||
                (a==169 && b==254) || (a==172 && b>=16 && b<=31) ||
                (a==192 && (b==168 || (b==0 && (c==0 || c==2)) || (b==88 && c==99))) ||
                (a==198 && (b==18 || b==19 || (b==51 && c==100))) ||
                (a==203 && b==0 && c==113)) bad=1
        }
        END { exit !(ok && seen && !bad) }'
}
if [ "$checkmode" != legacy ]; then
    canary=$(lua "$here/engine/options.lua" get firefox_canary)
    if [ "$canary" = 1 ];then
        dig +tries=1 +timeout=3 +noall +comments @127.0.0.1 -p 2002 use-application-dns.net A |grep -q 'status: NXDOMAIN'
    fi
fi
# The remote chain can take 2+4+3 seconds. Run independent probes together
# within control.sh's 26-second deadline, reaping every child even on failure.
trap 'wait; exit 1' HUP INT TERM
lookup 3053 www.qq.com 8 & adg=$!
lookup 2005 weixin.qq.com 8 & lan=$!
lookup 2002 example.org 11 & first=$!
lookup 2002 www.github.com 11 & second=$!
local_ok=1
remote_ok=0
wait "$adg" || local_ok=0
wait "$lan" || local_ok=0
if wait "$first"; then remote_ok=1; fi
if wait "$second"; then remote_ok=1; fi
trap - HUP INT TERM
test "$local_ok" = 1 && test "$remote_ok" = 1 || exit 1
# A cached DNS reply does not establish that the process survived the probes.
"$here/engine/state.sh" running
echo "health OK: $mode, DNS, ADG, core, TCP/UDP, policy routing"
