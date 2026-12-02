#!/bin/sh
# Restore only the default-cache change. Keeps platform routing and DNS fallback.
set -eu
umask 077
test "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be
state=/etc/mt3600be-pw2-dns-cache
generator=/usr/lib/lua/luci/passwall2/util_sing-box.lua
feature=/usr/share/passwall2/mt3600be_default_cache.lua
before=3530f075cc5307dc5e0dc26e403fcac2edb8f726eaf2c107dd60856a4a7740b4
after=ef4ad2ff9655711a32fcf4447645a70ed474e3b2d512ac205980824e43584803
module=51cc47f0c1d903e94785f3f7a903fecfabbec90f9f1ab44d5a37b82d65a7936b
sha() { sha256sum "$1" | cut -d' ' -f1; }
lock=/tmp/.mt3600be-passwall2-dns.lock
mkdir "$lock";tmp=
trap 'if [ -n "$tmp" ]; then rm -f "$tmp"; fi; rmdir "$lock"' EXIT
trap 'exit 1' HUP INT TERM
for f in "$state" "$generator" "$feature" "$state/previous.lua" "$state/remove.sh"; do test ! -L "$f"; done
current=$(sha "$generator")
case "$current" in "$before"|"$after") :;; *) echo 'Generator changed; leaving files intact'; exit 1;; esac
if [ -e "$feature" ]; then test "$(sha "$feature")" = "$module"; fi
if [ -e "$state/previous.lua" ]; then test "$(sha "$state/previous.lua")" = "$before"; fi
if [ "$current" = "$after" ]; then
    test -f "$state/previous.lua"
    tmp=$(mktemp "$generator.XXXXXX");cp "$state/previous.lua" "$tmp";chmod 644 "$tmp";mv -f "$tmp" "$generator";tmp=
fi
test "$(sha "$generator")" = "$before"
rm -f "$feature" "$state/previous.lua" "$state/remove.sh"
if [ -d "$state" ]; then rmdir "$state"; fi
echo 'Default remote DNS cache change removed. Reload PassWall2 to apply.'
