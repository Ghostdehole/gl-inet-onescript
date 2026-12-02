#!/bin/sh
# Restore only the exact upstream generator that was retained at installation.
set -eu
umask 077
state=/etc/mt3600be-pw2-dns
active=/usr/lib/lua/luci/passwall2/util_sing-box.lua
helper=/usr/share/passwall2/mt3600be_dns.lua
stock=9420540bd390652905b19e684a7a0250848b51522737e297b72901db3a506dea
patched=3530f075cc5307dc5e0dc26e403fcac2edb8f726eaf2c107dd60856a4a7740b4
module=37e935d8464f2e0b2ac50021d31ffde0a8171e1924591904dce51d22829c54cb
fixed=8072209125190851ac34385a1dd1209ef03e7c9823151445d31bbe7bc3b1d8ae
legacy=85d1cc1d297bea9f802554c2631ccb0b798ec0f5dcb42e3b5c190710b6e7690d
hash() { sha256sum "$1" | cut -d' ' -f1; }
test "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be
lock=/tmp/.mt3600be-passwall2-dns.lock
mkdir "$lock"
tmp=
trap 'if [ -n "$tmp" ]; then rm -f "$tmp"; fi; rmdir "$lock"' EXIT
trap 'exit 1' INT TERM HUP
for f in "$active" "$helper" "$state" "$state/upstream.lua" "$state/remove.sh"; do test ! -L "$f"; done
current=$(hash "$active")
test "$current" = "$stock" || test "$current" = "$patched"
if [ -e "$helper" ]; then case $(hash "$helper") in "$module"|"$fixed"|"$legacy") :;; *) exit 1;; esac; fi
if [ -e "$state/verified-uncompressed.lua" ]; then test ! -L "$state/verified-uncompressed.lua"; test "$(hash "$state/verified-uncompressed.lua")" = "$fixed"; fi
if [ -e "$state/upstream.lua" ]; then test "$(hash "$state/upstream.lua")" = "$stock"; fi
if [ "$current" = "$patched" ]; then
    test -f "$state/upstream.lua"
    tmp=$(mktemp "$active.XXXXXX")
    cp "$state/upstream.lua" "$tmp"
    chmod 644 "$tmp"
    mv -f "$tmp" "$active"
    tmp=
fi
test "$(hash "$active")" = "$stock"
rm -f "$helper" "$state/upstream.lua" "$state/remove.sh" "$state/verified-uncompressed.lua" "$state/disable-compaction.sh" "$state/verify.lua"
if [ -d "$state" ]; then rmdir "$state"; fi
echo "Restored stock DNS generator. Reload PassWall2 to apply."
