#!/bin/sh
set -eu
umask 077
pkg=$(CDPATH='' cd -- "$(dirname "$0")/dns" && pwd -P)
generator=/usr/lib/lua/luci/passwall2/util_sing-box.lua
upstream=/etc/mt3600be-pw2-dns/upstream.lua
state=/etc/mt3600be-pw2-dns
cache_state=/etc/mt3600be-pw2-dns-cache
modules=/usr/share/passwall2
stock=9420540bd390652905b19e684a7a0250848b51522737e297b72901db3a506dea
patched=3530f075cc5307dc5e0dc26e403fcac2edb8f726eaf2c107dd60856a4a7740b4
cached=ef4ad2ff9655711a32fcf4447645a70ed474e3b2d512ac205980824e43584803
digest() { sha256sum "$1" | cut -d' ' -f1; }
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
active_digest=
if [ -f "$generator" ] && [ ! -L "$generator" ]; then active_digest=$(digest "$generator"); fi
case "$active_digest" in "$stock"|"$patched"|"$cached") supported=1;; *) supported=0;; esac
bin=$(uci -q get 'passwall2.@global_app[0].sing_box_file' || :)
core=$("${bin:-/usr/bin/sing-box}" version 2>/dev/null | awk 'NR==1 { print $3 }')
if [ "$supported" != 1 ] || [ "$(cat /etc/version.build)" != 1204 ] || [ "$core" != 1.14.7 ] ||
   [ ! -f "$source" ] || [ -L "$source" ] ||
   [ "$(digest "$source")" != "$stock" ]; then
    echo 'DNS 适配要求固件 1204、sing-box 1.14.7 和 PassWall2 26.12.1-1 的已知生成器。' >&2
    [ "$1" = if-supported ] && exit 0
    exit 1
fi
stage=$(mktemp -d /tmp/mt3600be-dns.XXXXXXXX)
case "$stage" in /tmp/mt3600be-dns.????????) ;; *) exit 1;; esac
lock=/tmp/.mt3600be-passwall2-dns.lock
mkdir "$lock" || { rmdir "$stage"; exit 1; }
changed=0
files="$modules/mt3600be_dns.lua $modules/mt3600be_default_cache.lua $state/upstream.lua $state/remove.sh $state/verified-uncompressed.lua $state/disable-compaction.sh $state/verify.lua $cache_state/previous.lua $cache_state/remove.sh"
restore() {
    if ! cmp -s "$generator" "$stage/initial-generator"; then
        [ "$(digest "$generator")" = "$cached" ] || return 1
        tmp=$(mktemp "$generator.XXXXXXXX") || return 1
        cp -p "$stage/initial-generator" "$tmp" && mv -f "$tmp" "$generator" ||
            { rm -f "$tmp"; return 1; }
    fi
    n=0
    for f in $files; do
        n=$((n+1))
        saved="$stage/before/$n"
        if [ -f "$saved" ]; then
            if ! cmp -s "$saved" "$f"; then
                tmp=$(mktemp "$f.XXXXXXXX") || return 1
                cp -p "$saved" "$tmp" && mv -f "$tmp" "$f" || { rm -f "$tmp"; return 1; }
            fi
        else
            rm -f "$f" || return 1
        fi
    done
    for dir in "$state" "$cache_state"; do
        if [ ! -e "$stage/before/${dir##*/}.existed" ] && [ -d "$dir" ]; then rmdir "$dir" || return 1; fi
    done
}
finish() {
    rc=$?
    trap - EXIT HUP INT TERM
    if [ "$changed" = 1 ] && ! restore; then
        echo "DNS restoration incomplete. File backups: $stage/before" >&2
        rmdir "$lock"
        exit 1
    fi
    rm -rf "$stage"
    rmdir "$lock"
    exit "$rc"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM
cp "$pkg"/*.sh "$pkg"/*.lua "$stage/"
awk -v cache=0 -f "$pkg/hooks.awk" "$source" > "$stage/util_sing-box.with-dns.lua"
awk -v cache=1 -f "$pkg/hooks.awk" "$source" > "$stage/util_sing-box.with-cache.lua"
(cd "$stage" && printf '%s\n' \
    '3530f075cc5307dc5e0dc26e403fcac2edb8f726eaf2c107dd60856a4a7740b4  util_sing-box.with-dns.lua' \
    'ef4ad2ff9655711a32fcf4447645a70ed474e3b2d512ac205980824e43584803  util_sing-box.with-cache.lua' | sha256sum -c -)
mkdir "$stage/before"
for dir in "$state" "$cache_state"; do
    [ ! -L "$dir" ]
    if [ -e "$dir" ]; then [ -d "$dir" ]; : > "$stage/before/${dir##*/}.existed"; fi
done
n=0
for f in $files; do
    n=$((n+1))
    [ ! -L "$f" ]
    if [ -e "$f" ]; then
        [ -f "$f" ]
        cp -p "$f" "$stage/before/$n"
    fi
done
test "$(digest "$generator")" = "$active_digest"
cp -p "$generator" "$stage/initial-generator"
changed=1
# Prepare both sets of helpers while the old generator is still active.
MT3600BE_DNS_PREPARE="$stage" sh "$stage/install.sh"
MT3600BE_DNS_PREPARE="$stage" sh "$stage/cache-install.sh"
test "$(digest "$generator")" = "$active_digest"
if [ "$active_digest" != "$cached" ]; then
    tmp=$(mktemp "$generator.XXXXXXXX")
    cp "$stage/util_sing-box.with-cache.lua" "$tmp" && chmod 644 "$tmp" && mv -f "$tmp" "$generator" ||
        { rm -f "$tmp"; exit 1; }
fi
changed=0
echo 'DNS 适配文件就绪。运行中的 PassWall2 会在下次重载时使用。'
