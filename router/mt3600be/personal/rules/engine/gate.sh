#!/bin/sh
# Temporary transition guard. No edits to the fw4/passwall2 tables or UCI.
set -eu
umask 077
state=/tmp/rr2-mt3600be-gate
spec() {
cat <<'NFT'
table ip rr2_transition {
    set pending {
        type ifname
        flags timeout
        elements = { "br-lan" timeout 12m }
    }
    chain block_public_during_restart {
        type filter hook forward priority -2; policy accept;
        iifname @pending ip daddr { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/4, 240.0.0.0/4 } return
        iifname @pending meta l4proto { tcp, udp } counter drop
    }
    chain block_plain_dns_during_restart {
        type filter hook input priority -2; policy accept;
        iifname @pending meta l4proto { tcp, udp } th dport 53 counter drop
    }
}
NFT
}
owned() { [ -f "$state" ] && [ ! -L "$state" ] && [ "$(cat "$state")" = rr2-transition-v1 ] &&
    nft list chain ip rr2_transition block_public_during_restart >/dev/null 2>&1; }
case "${1:-}" in
check) spec | nft -c -f - ;;
on)
    if nft list table ip rr2_transition >/dev/null 2>&1;then
        owned || exit 1
        { echo 'delete table ip rr2_transition'; spec; } | nft -f -
    else
        test ! -L "$state";spec | nft -c -f -
        echo rr2-transition-v1 > "$state"
        spec | nft -f -
    fi
    ;;
off)
    tables=$(nft list tables) || exit 1
    if printf '%s\n' "$tables" | grep -qxF 'table ip rr2_transition';then
        owned || exit 1
        nft delete table ip rr2_transition
        tables=$(nft list tables) || exit 1
        if printf '%s\n' "$tables" | grep -qxF 'table ip rr2_transition';then exit 1;fi
    fi
    if [ -f "$state" ] && [ ! -L "$state" ] && [ "$(cat "$state")" = rr2-transition-v1 ];then rm -f "$state";fi
    ;;
*) exit 1;;
esac
