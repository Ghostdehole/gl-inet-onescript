#!/bin/sh
# Only the disposable 26.12.1 dnsmasq cache. No writes to helper_dnsmasq.lua
# or to the router's own dnsmasq/ADG configuration. Never export node names.
set -efu
umask 077
d=/tmp/etc/passwall2/acl/acl_default_dnsmasq
c=/tmp/etc/passwall2_tmp/dnsmasq_acl_default
case "$1" in
verify)
    test -L "$d.d" && test "$(readlink "$d.d")" = "$c" || exit 1
    test -d "$c" && test ! -L "$c" && test -f "$d.conf" && test ! -L "$d.conf" || exit 1
    test -z "$(ls -A "$c")"
    grep -qx 'no-resolv' "$d.conf"
    grep -qx "conf-dir=$d.d" "$d.conf"
    awk '/^[ \t]*port[ \t]*=/{if($0!="port=2005")exit 1; n++} END{if(n!=1)exit 1}' "$d.conf" ||
        { echo 'MT3600BE: expected default ACL dnsmasq port 2005' >&2; exit 1; }
    awk '/^[ \t]*(server|nftset|ipset)=/{if($0!="server=127.0.0.1#2002")exit 1; n++} END{if(n!=1)exit 1}' "$d.conf"
    ;;
prepare)
    test "$(sha256sum /usr/share/passwall2/helper_dnsmasq.lua |cut -d' ' -f1)" = ff50c64057d331f20b91fe6ef427f26a1a1f473ded6c66740da81dfe03e444eb
    test "$(uci -q get 'passwall2.@global[0].dns_redirect' || echo 1)" = 1
    test "$(uci -q get 'passwall2.@global[0].direct_dns_protocol')" = udp
    test ! -L "$c" && test ! -L "$c.txt" && test ! -L /tmp/etc/passwall2_tmp || exit 1
    # In this build, check -c runs synchronously BEFORE add_rule, run -c AFTER it.
    # An empty hit delegates every client query to sing-box. Only exact node
    # names are eligible for direct bootstrap there, never *.node or CDN IPs.
    auto=$(uci show 'dhcp.@dnsmasq[0]' | grep '\.server=' | awk -F '=' '{print $2}' |
        tr -d "'" | tr ' ' '\n' | grep -v '/' | awk 'NF {print ($1 ~ /#/ ? $1 : $1"#53")}' |
        head -2 | tr '\n' ',' | sed 's/,$//')
    if [ -z "$auto" ];then
        file=/tmp/resolv.conf.d/resolv.conf.auto
        [ -s "$file" ] || file=/tmp/resolv.conf.auto
        auto=$(grep -Eo '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' "$file" 2>/dev/null |
            grep -vE '^(0\.0\.0\.0|127\.0\.0\.1)$' | awk '!seen[$0]++' | head -2 | tr '\n' ',' | sed 's/,$//')
    fi
    # Match the upstream cache key, including the md5sum stdin marker.
    digest=$(echo -n $(uci show passwall2 | grep '\.address') | md5sum)
    key="$d.d$d.conf${auto:-119.29.29.29}127.0.0.1#3053127.0.0.1#2002${digest}1"
    mkdir -p "$c"
    for name in $(ls -A "$c"); do
        case "$name" in 001-server.conf|ipset.conf) test -f "$c/$name" && test ! -L "$c/$name" || exit 1;; *) exit 1;; esac
    done
    # Delete only generated node directives in RAM. Force a fresh native
    # cache on switching to Xray or detaching this adapter (see release).
    rm -f "$c/001-server.conf" "$c/ipset.conf"
    tmp=$(mktemp "$c.txt.XXXXXXXX")
    printf '%s' "$key" >"$tmp"
    mv -f "$tmp" "$c.txt"
    ;;
release)
    test ! -L "$c.txt"
    rm -f "$c.txt"
    ;;
*) exit 2 ;;
esac
