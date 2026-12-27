#!/bin/sh
set -eu
umask 077
cfg=/etc/config/passwall2
home=/usr/libexec/routing-rules/engine
opts=/etc/mt3600be-routing/options.json
dir=/tmp/mt3600be-routing
store=/usr/share/routing-rules
active=/tmp/etc/passwall2/acl/acl_default.json
quiet(){
    local changes delta
    changes=$(uci -q changes passwall2) && [ -z "$changes" ] || return 1
    for delta in /var/run/rpcd/uci-*/passwall2 /tmp/run/rpcd/uci-*/passwall2;do
        [ ! -s "$delta" ] || return 1
    done
}
integrity(){
    local list=/etc/mt3600be-routing/files file digest skip=
    [ -s "$list" ] && [ ! -L "$list" ] || return 1
    # Only the entry repair preflight may omit the missing stub. Normal
    # startup, rule updates and RPC still require every file byte-for-byte.
    if [ "${1:-}" = dependencies ];then skip=$home/launch.sh
    else [ -x "$home/launch.sh" ] || return 1;fi
    grep -q " $home/launch.sh\$" "$list" || return 1
    while read -r digest file;do
        [ "$file" != "$skip" ] || continue
        test -f "$file" && test ! -L "$file" || return 1
    done <"$list"
    awk -v skip="$skip" '$2!=skip {print $1"  "$2}' "$list" | sha256sum -c - >/dev/null 2>&1 || return 1
    case "$(/usr/bin/sing-box version | head -1)" in
        'sing-box version 1.14.7'|'sing-box version 1.14.9'|'sing-box version 1.14.11') ;;
        *) return 1 ;;
    esac
    sha256sum -c - >/dev/null 2>&1 <<'PINS'
9420540bd390652905b19e684a7a0250848b51522737e297b72901db3a506dea  /usr/lib/lua/luci/passwall2/util_sing-box.lua
ff50c64057d331f20b91fe6ef427f26a1a1f473ded6c66740da81dfe03e444eb  /usr/share/passwall2/helper_dnsmasq.lua
39d439a69ef46f84b38cf881584c668adb90fca467cbae0700f5f539a0b27a8d  /usr/share/passwall2/app.sh
e5b80f77413ec0bba513998b1ba28bba318b4657dfadc732143ecdd5a73912d2  /usr/share/passwall2/utils.sh
PINS
}
forwarding(){
    # Read the same kernel state for the status page and the post-apply check.
    local mangle dns
    mangle=$(nft list chain inet passwall2 PSW2_MANGLE 2>/dev/null) || return 1
    dns=$(nft list chain inet passwall2 PSW2_DNS 2>/dev/null) || return 1
    printf '%s\n' "$mangle" | grep -Eq 'udp .*tproxy ip to :2001([[:space:]]|$)' || return 1
    for proto in tcp udp; do
        printf '%s\n' "$dns" | grep -Eq "(^|[[:space:]])$proto .*dport 53 .*redirect to :2005([[:space:]]|$)" || return 1
    done
    ip -4 route show table 999 2>/dev/null | grep -Eq '^local (default|0\.0\.0\.0/0) .*dev lo([[:space:]]|$)' || return 1
    ip -4 rule show 2>/dev/null | grep -Eq 'fwmark 0x50005732([/[:space:]]).*lookup 999([[:space:]]|$)' || return 1
    if printf '%s\n' "$mangle" | grep -Eq 'tcp .*tproxy ip to :2001([[:space:]]|$)'; then echo tproxy
    elif nft list chain inet passwall2 PSW2_NAT 2>/dev/null | grep -Eq 'tcp .*redirect to :2001([[:space:]]|$)'; then echo redirect
    else return 1; fi
}
running(){
    # A parallel check uses the same -c argument. An old daemon can also
    # outlive a manual replacement of the executable at its original path.
    local pid found=0
    for pid in $(pidof sing-box 2>/dev/null);do
        case "$pid" in ''|*[!0-9]*) continue;;esac
        [ -r "/proc/$pid/cmdline" ] || continue
        if tr '\000' '\n' <"/proc/$pid/cmdline" | awk -v file="$active" '
            NR==2 {run=($0=="run")}
            prev=="-c" && $0==file {config=1}
            {prev=$0} END {exit !(run && config)}';then
            [ "/proc/$pid/exe" -ef /usr/bin/sing-box ] || return 1
            found=1
        fi
    done
    [ "$found" = 1 ]
}
ready(){
    test -f "$dir/prepared" && test ! -L "$dir/prepared" || return 1
    sha256sum -c "$dir/prepared" >/dev/null 2>&1 || return 1
    running
}
revision(){
    {
        for p in "$opts" "$cfg" "$store/current/release" "$store/current/active-slot" "$store/previous/release" "$store/paused" "$home/launch.sh" /etc/mt3600be-routing/files;do
            if [ -f "$p" ];then sha256sum "$p";else echo absent;fi
        done
    } | sha256sum |cut -c1-24
}
case "$1" in
    quiet) quiet ;;
    integrity) integrity ;;
    dependencies) integrity dependencies ;;
    forwarding) forwarding ;;
    running) running ;;
    rev) revision ;;
    info)
        revision
        quiet && echo clean || echo pending
        "$home/protect.sh" status && echo guarded || echo open
        [ -e "$store/paused" ] && echo paused || echo normal
        if grep -qxF '0 * * * * /usr/libexec/routing-rules/check-scheduled.sh daily' /etc/crontabs/root 2>/dev/null;then
            echo daily
        elif grep -qF '/usr/libexec/routing-rules/check-scheduled.sh' /etc/crontabs/root 2>/dev/null;then echo scheduled
        else echo manual;fi
        if [ -s "$store/current/active-slot" ] && ready && "$home/dns-cache.sh" verify >/dev/null 2>&1; then
            forwarding || echo inactive
        else echo inactive;fi
        /usr/bin/sing-box version 2>/dev/null|awk 'NR==1{ver=$3}END{print ver?ver:"-"}'
        integrity && echo intact || echo mismatch
        apply=idle
        for mark in "$dir"/apply.????????/pending "$dir"/apply.????????/recovery;do
            [ ! -e "$mark" ] && [ ! -L "$mark" ] || { apply=pending;break; }
        done
        echo "$apply"
        ;;
    *) exit 2 ;;
esac
