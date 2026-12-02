#!/bin/sh
set -eu
umask 077
pkg=$(CDPATH='' cd -- "$(dirname "$0")/dns" && pwd -P)
generator=/usr/lib/lua/luci/passwall2/util_sing-box.lua
upstream=/etc/mt3600be-pw2-dns/upstream.lua
case "${1:-}" in
remove)
    if [ -f /etc/mt3600be-pw2-dns-cache/remove.sh ]; then sh "$pkg/cache-remove.sh"; fi
    if [ -f /etc/mt3600be-pw2-dns/remove.sh ]; then sh "$pkg/remove.sh"; fi
    exit 0 ;;
install|if-supported) ;;
*) exit 2 ;;
esac
source=$generator
if [ -f "$upstream" ]; then source=$upstream; fi
bin=$(uci -q get 'passwall2.@global_app[0].sing_box_file' || :)
core=$("${bin:-/usr/bin/sing-box}" version 2>/dev/null | awk 'NR==1 { print $3 }')
if [ "$(cat /etc/version.build)" != 1204 ] || [ "$core" != 1.14.7 ] ||
   [ ! -f "$source" ] || [ -L "$source" ] ||
   [ "$(sha256sum "$source" | cut -d' ' -f1)" != 9420540bd390652905b19e684a7a0250848b51522737e297b72901db3a506dea ]; then
    echo 'DNS 适配要求固件 1204、sing-box 1.14.7 和 PassWall2 26.12.1-1 的已知生成器。' >&2
    [ "$1" = if-supported ] && exit 0
    exit 1
fi
stage=$(mktemp -d /tmp/mt3600be-dns.XXXXXXXX)
case "$stage" in /tmp/mt3600be-dns.????????) ;; *) exit 1;; esac
trap 'rm -rf "$stage"' EXIT
trap 'exit 1' HUP INT TERM
cp "$pkg"/*.sh "$pkg"/*.lua "$stage/"
awk -v cache=0 -f "$pkg/hooks.awk" "$source" > "$stage/util_sing-box.with-dns.lua"
awk -v cache=1 -f "$pkg/hooks.awk" "$source" > "$stage/util_sing-box.with-cache.lua"
(cd "$stage" && printf '%s\n' \
    '3530f075cc5307dc5e0dc26e403fcac2edb8f726eaf2c107dd60856a4a7740b4  util_sing-box.with-dns.lua' \
    'ef4ad2ff9655711a32fcf4447645a70ed474e3b2d512ac205980824e43584803  util_sing-box.with-cache.lua' | sha256sum -c -)
sh "$stage/install.sh"
sh "$stage/cache-install.sh"
echo 'DNS 适配文件就绪。运行中的 PassWall2 会在下次重载时使用。'
