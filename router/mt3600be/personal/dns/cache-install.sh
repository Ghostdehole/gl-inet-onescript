#!/bin/sh
# Add an independent opt-out for default DNS caching to the verified generator.
set -eu
umask 077
pkg=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
test "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be
test "$(cat /etc/version.build)" = 1204
bin=$(uci -q get 'passwall2.@global_app[0].sing_box_file' || :)
test "$("${bin:-/usr/bin/sing-box}" version | awk 'NR==1{print $3}')" = 1.14.7
state=/etc/mt3600be-pw2-dns-cache
generator=/usr/lib/lua/luci/passwall2/util_sing-box.lua
feature=/usr/share/passwall2/mt3600be_default_cache.lua
before=3530f075cc5307dc5e0dc26e403fcac2edb8f726eaf2c107dd60856a4a7740b4
after=ef4ad2ff9655711a32fcf4447645a70ed474e3b2d512ac205980824e43584803
module=51cc47f0c1d903e94785f3f7a903fecfabbec90f9f1ab44d5a37b82d65a7936b
sha() { sha256sum "$1" | cut -d' ' -f1; }
lock=/tmp/.mt3600be-passwall2-dns.lock
prepare=${MT3600BE_DNS_PREPARE:-}
if [ -n "$prepare" ]; then [ "$prepare" = "$pkg" ] && [ -d "$lock" ] || exit 1; else mkdir "$lock"; fi
tmp=
trap 'if [ -n "$tmp" ]; then rm -f "$tmp"; fi; if [ -z "$prepare" ]; then rmdir "$lock"; fi' EXIT
trap 'exit 1' HUP INT TERM
copy() { tmp=$(mktemp "$2.XXXXXX");cp "$1" "$tmp";chmod "$3" "$tmp";mv -f "$tmp" "$2";tmp=; }
for f in "$state" "$generator" "$feature" "$state/previous.lua" "$state/remove.sh"; do test ! -L "$f"; done
current=$(sha "$generator")
baseline=$generator
case "$current" in
    "$before"|"$after") :;;
    9420540bd390652905b19e684a7a0250848b51522737e297b72901db3a506dea)
        [ -n "$prepare" ]; baseline=$pkg/util_sing-box.with-dns.lua;;
    *) echo 'Generator drift; stopped'; exit 1;;
esac
test "$(sha "$pkg/util_sing-box.with-cache.lua")" = "$after"
test "$(sha "$pkg/default-cache.lua")" = "$module"
if [ -e "$feature" ]; then test "$(sha "$feature")" = "$module"; fi
if [ ! -d "$state" ]; then mkdir -m 700 "$state"; fi
if [ -f "$state/previous.lua" ]; then test "$(sha "$state/previous.lua")" = "$before"; else test "$(sha "$baseline")" = "$before";copy "$baseline" "$state/previous.lua" 600; fi
if [ -e "$state/remove.sh" ]; then test "$(sha "$state/remove.sh")" = "$(sha "$pkg/cache-remove.sh")"; else copy "$pkg/cache-remove.sh" "$state/remove.sh" 700; fi
if [ ! -e "$feature" ]; then copy "$pkg/default-cache.lua" "$feature" 644; fi
if [ "$current" = "$before" ] && [ -z "$prepare" ]; then copy "$pkg/util_sing-box.with-cache.lua" "$generator" 644; fi
echo 'Default remote DNS cache correction installed for the next PassWall2 reload.'
