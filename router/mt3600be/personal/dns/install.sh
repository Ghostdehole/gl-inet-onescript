#!/bin/sh
# Installs files only. The caller controls the PassWall2 reload and rollback.
set -eu
umask 077
pkg=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
active=/usr/lib/lua/luci/passwall2/util_sing-box.lua
helper=/usr/share/passwall2/mt3600be_dns.lua
state=/etc/mt3600be-pw2-dns
stock=9420540bd390652905b19e684a7a0250848b51522737e297b72901db3a506dea
patched=3530f075cc5307dc5e0dc26e403fcac2edb8f726eaf2c107dd60856a4a7740b4
cached=ef4ad2ff9655711a32fcf4447645a70ed474e3b2d512ac205980824e43584803
module=37e935d8464f2e0b2ac50021d31ffde0a8171e1924591904dce51d22829c54cb
fixed=8072209125190851ac34385a1dd1209ef03e7c9823151445d31bbe7bc3b1d8ae
previous_module=fcaded6ba011fc01e2c0ad1b0860a4a76df75d2aa39e74b7cb8eed289bebda16
previous_fixed=b77726a8c07dab7c7c8e9d04bae92b409f0cc2e3f6376d571cd34fae032db6dc
legacy=85d1cc1d297bea9f802554c2631ccb0b798ec0f5dcb42e3b5c190710b6e7690d
old_remove=389c58204914c5a864c7dbb52bddc4ba4695ff6a0296c6fd1d3f2c3f1fa941ff
previous_remove=2368413c5bf698ca258ed43d171d4b802dcf59fe6e43dcd099dcfd8f599b4463
previous_disable=35f222f4d54292dc401421a10f1888aab3b07355304236e631ab80093976baa9
previous_verify=2d502368d5a63ad842d16febee649b2741b2ff3bcc4ff1c9a887ccdbf1adbacf
hash() { sha256sum "$1" | cut -d' ' -f1; }
lock=/tmp/.mt3600be-passwall2-dns.lock
test "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be
test "$(cat /etc/version.build)" = 1204
bin=$(uci -q get 'passwall2.@global_app[0].sing_box_file' || :)
test "$("${bin:-/usr/bin/sing-box}" version | awk 'NR==1{print $3}')" = 1.14.7
prepare=${MT3600BE_DNS_PREPARE:-}
if [ -n "$prepare" ]; then [ "$prepare" = "$pkg" ] && [ -d "$lock" ] || exit 1; else mkdir "$lock"; fi
tmp=
trap 'if [ -n "$tmp" ]; then rm -f "$tmp"; fi; if [ -z "$prepare" ]; then rmdir "$lock"; fi' EXIT
trap 'exit 1' INT TERM HUP
atomic_copy() {
    tmp=$(mktemp "$2.XXXXXX")
    cp "$1" "$tmp"
    chmod "$3" "$tmp"
    mv -f "$tmp" "$2"
    tmp=
}
test ! -L "$active"
test ! -L "$helper"
test ! -L "$state"
test "$(hash "$pkg/util_sing-box.with-dns.lua")" = "$patched"
test "$(hash "$pkg/mt3600be_dns.lua")" = "$module"
test "$(hash "$pkg/mt3600be_dns_core.lua")" = "$fixed"
current=$(hash "$active")
case "$current" in "$stock"|"$patched"|"$cached") :;; *) exit 1;; esac
desired=mt3600be_dns.lua
if [ -e "$helper" ]; then
    case $(hash "$helper") in
        "$fixed"|"$previous_fixed") desired=mt3600be_dns_core.lua;;
        "$module"|"$previous_module"|"$legacy") :;;
        *) exit 1;;
    esac
fi
if [ ! -d "$state" ]; then mkdir -m 700 "$state"; fi
for f in "$state/upstream.lua" "$state/remove.sh" "$state/verified-uncompressed.lua" "$state/disable-compaction.sh" "$state/verify.lua"; do test ! -L "$f"; done
if [ -f "$state/upstream.lua" ]; then
    test "$(hash "$state/upstream.lua")" = "$stock"
else
    test "$current" = "$stock"
    atomic_copy "$active" "$state/upstream.lua" 600
fi
validate_state() {
    [ ! -e "$state/$2" ] || {
        digest=$(hash "$state/$2")
        test "$digest" = "$(hash "$pkg/$1")" || test "$digest" = "$3" || test "$digest" = "${4:-none}"
    }
}
validate_state remove.sh remove.sh "$previous_remove" "$old_remove"
validate_state mt3600be_dns_core.lua verified-uncompressed.lua "$previous_fixed"
validate_state disable-compaction.sh disable-compaction.sh "$previous_disable"
validate_state verify.lua verify.lua "$previous_verify"
for pair in 'remove.sh remove.sh' 'mt3600be_dns_core.lua verified-uncompressed.lua' 'disable-compaction.sh disable-compaction.sh' 'verify.lua verify.lua'; do
    set -- $pair
    if [ ! -e "$state/$2" ] || [ "$(hash "$state/$2")" != "$(hash "$pkg/$1")" ]; then atomic_copy "$pkg/$1" "$state/$2" 700; fi
done
if [ ! -e "$helper" ] || [ "$(hash "$helper")" != "$(hash "$pkg/$desired")" ]; then atomic_copy "$pkg/$desired" "$helper" 644; fi
if [ "$current" = "$stock" ] && [ -z "$prepare" ]; then atomic_copy "$pkg/util_sing-box.with-dns.lua" "$active" 644; current=$patched; fi
test "$(hash "$active")" = "$current"
test "$(hash "$helper")" = "$(hash "$pkg/$desired")"
echo "DNS hook installed. Reload PassWall2 in the enclosing transaction."
