#!/bin/sh
# Retain the DNS correctness fix while disabling only adjacent-rule compaction.
set -eu
test "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be
helper=/usr/share/passwall2/mt3600be_dns.lua
fixed=/etc/mt3600be-pw2-dns/verified-uncompressed.lua
hash() { sha256sum "$1" | cut -d' ' -f1; }
test ! -L "$helper" && test ! -L "$fixed"
correct=8072209125190851ac34385a1dd1209ef03e7c9823151445d31bbe7bc3b1d8ae
packed=37e935d8464f2e0b2ac50021d31ffde0a8171e1924591904dce51d22829c54cb
test "$(hash "$fixed")" = "$correct"
case $(hash "$helper") in "$correct") exit 0;; "$packed") :;; *) exit 1;; esac
lock=/tmp/.mt3600be-passwall2-dns.lock
mkdir "$lock"
tmp=
trap 'if [ -n "$tmp" ]; then rm -f "$tmp"; fi; rmdir "$lock"' EXIT
trap 'exit 1' INT TERM HUP
test "$(hash "$helper")" = "$packed"
tmp=$(mktemp "$helper.XXXXXX")
cp "$fixed" "$tmp"
chmod 644 "$tmp"
mv -f "$tmp" "$helper"
tmp=
echo 'DNS compaction disabled; DNS fallback condition fix retained. Reload PassWall2 to apply.'
