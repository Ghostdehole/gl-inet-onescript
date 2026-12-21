#!/bin/sh
# Optional IPv4 fail-closed on the main LAN. Intercepted packets go to INPUT
# (not FORWARD); proxy and ADG sockets originate on the router. Leave them alone.
set -eu
umask 077
here=/usr/libexec/routing-rules/engine
spec() {
cat <<'NFT'
table ip mt3600be_lan_guard {
    chain rr_lan_v1 {
        type filter hook forward priority -5; policy accept;
        iifname "br-lan" ip daddr { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/4, 240.0.0.0/4 } return
        iifname "br-lan" meta l4proto { tcp, udp } counter drop
    }
    chain rr_dns_v1 {
        type filter hook input priority -5; policy accept;
        iifname "br-lan" meta l4proto { tcp, udp } th dport 53 counter drop
    }
}
NFT
}
active() {
    nft list chain ip mt3600be_lan_guard rr_lan_v1 2>/dev/null | grep -q 'counter .*drop' &&
    nft list chain ip mt3600be_lan_guard rr_dns_v1 2>/dev/null | grep -q 'dport 53 .*drop'
}
mode=${1:-status}
if [ "$mode" = sync ]; then
    # A failed read is never permission to tear down an existing guard.
    # Keep the last explicit choice across a cold boot, without rewriting
    # flash on every service restart or persisting temporary transaction guards.
    last=/etc/mt3600be-routing/startup-guard
    test ! -L "$last" && { test ! -e "$last" || test -f "$last"; } || exit 1
    previous=$(cat "$last" 2>/dev/null || :)
    if ! value=$(lua "$here/options.lua" get startup_guard); then value=unknown; fi
    case "$value" in
        1) mode=on ;;
        0) mode=off ;;
        *)
            echo 'MT3600BE: cannot read startup guard setting, preserving protection' >&2
            if [ "$previous" = 1 ]; then
                "$here/protect.sh" on || { echo 'MT3600BE: startup guard restoration failed' >&2; exit 3; }
            fi
            exit 1 ;;
    esac
    if [ "$previous" != "$value" ]; then
        tmp=$(mktemp "$last.XXXXXXXX")
        trap 'rm -f "$tmp"' EXIT
        printf '%s\n' "$value" >"$tmp"
        mv -f "$tmp" "$last"
        trap - EXIT
    fi
fi
case "$mode" in
    status) active ;;
    check) spec | nft -c -f - ;;
    on)
        if nft list table ip mt3600be_lan_guard >/dev/null 2>&1;then active;exit;fi
        spec | nft -c -f -
        spec | nft -f -
        active ;;
    off)
        if nft list table ip mt3600be_lan_guard >/dev/null 2>&1;then
            active || exit 1
            nft delete table ip mt3600be_lan_guard
        fi ;;
    *) exit 2 ;;
esac
