#!/bin/sh
# Only replace known adapter files. Preserve pre-existing files for removal.
set -eu
umask 077
pkg=$(CDPATH='' cd -- "$(dirname "$0")/rules" && pwd -P)
bin=/usr/libexec/routing-rules
web=/www/luci-static/resources
state=/etc/mt3600be-rule-tools
cron=/etc/crontabs/root
line="47 10,22 * * * $bin/check-scheduled.sh"
files='platform-catalog.js menu.json update-release.sh release-helper.lua check-scheduled.sh'
path_for() {
    case "$1" in
        platform-catalog.js) echo "$web/view/pw2-platform/catalog.js";;
        menu.json) echo /usr/share/luci/menu.d/pw2-platform-catalog.json;;
        *) echo "$bin/$1";;
    esac
}
sha() { sha256sum "$1" | cut -d' ' -f1; }
known() {
    case "$1:$2" in
        platform-catalog.js:e3f2d81b353cc4ccab5f49b37b486c270aab2e2a8f957032b6501e5eec30ec99|platform-catalog.js:bb7fda2cbcfc31f3de393c5cc32d2b7109c3cdf1166d13fadeff5fcd877d8791|\
        update-release.sh:d51ac3a5df951e4317065018941db7191eebbc087f6c4667df496a7f2c135c31|update-release.sh:51accce9a6430d38b6c7ba0ed1b19e8c540fca55a5c2e4c5e666e89ecd5921cd|update-release.sh:2cb7f149d0e7f783c1ad1be5033c840bb43bdd5b2ce855b9c2d59bd3995869dd|\
        check-scheduled.sh:6931a8bf2aa5544625985f2b8f20b85172e2dbc3cae7679dab8ea829a25d4bd4|\
        release-helper.lua:c41715624f55d134a133404a461d820fc8299e18936e178ccbaa0896ed022f5a|release-helper.lua:a7212f03510596e7d75ba789d3dbec60aab9f89e8effee6a41295f0f4ba4b436) return 0;;
    esac
    return 1
}
put() {
    local tmp
    tmp=$(mktemp "${2%/*}/.mt3600be-rr.XXXXXXXX")
    cp "$1" "$tmp" && chmod "$3" "$tmp" && mv -f "$tmp" "$2" || { rm -f "$tmp";return 1; }
}
refresh_menu() {
    for f in /tmp/luci-indexcache /tmp/luci-indexcache.*; do
        if [ -f "$f" ] && [ ! -L "$f" ]; then rm -f "$f"; fi
    done
}
test "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be
test "$(cat /etc/version.build)" = 1204
test ! -L "$state" && test ! -L "$bin" && test ! -L "$cron"
exec 7>/tmp/mt3600be-rule-tools.lock
flock -n 7 || { echo 'Another installer is active'; exit 1; }
data=$web/pw2-platform/catalog-v1.json
case "${1:-}" in
stage)
    for f in $files; do
        dst=$(path_for "$f");test ! -L "$dst"
        if [ -e "$dst" ] && ! cmp -s "$dst" "$pkg/$f"; then
            hash=$(sha "$dst")
            if ! known "$f" "$hash" && [ "$(cat "$state/$f.sha" 2>/dev/null || :)" != "$hash" ]; then
                echo "Unknown adapter file: $dst" >&2;exit 1
            fi
        fi
    done
    mkdir -p -m 755 "$bin" "$web/view/pw2-platform" "$web/pw2-platform"
    mkdir -p -m 700 "$state"
    for f in $files; do
        dst=$(path_for "$f")
        if [ ! -e "$state/$f.sha" ] && [ ! -e "$state/$f.orig" ] && [ -f "$dst" ]; then put "$dst" "$state/$f.orig" 600; fi
        case "$f" in *.sh) mode=755;; *) mode=644;; esac
        digest=$(sha "$pkg/$f")
        if ! cmp -s "$dst" "$pkg/$f"; then put "$pkg/$f" "$dst" "$mode"; fi
        printf '%s\n' "$digest" > "$state/$f.sha"
    done
    if [ ! -e "$data" ] && [ ! -L "$data" ]; then
        put "$pkg/empty-catalog.json" "$data" 644
        : > "$state/initial-catalog"
    fi
    refresh_menu ;;
subscribe)
    test -f "$bin/update-release.sh" && cmp -s "$pkg/update-release.sh" "$bin/update-release.sh"
    if [ -f "$cron" ] && grep -Fq "$bin/check-scheduled.sh" "$cron" && ! grep -Fxq "$line" "$cron"; then
        echo 'A custom rule update schedule already exists.' >&2; exit 1
    fi
    if [ -L /usr/share/routing-rules/current ]; then action=update; else action=install; fi
    sh "$bin/update-release.sh" "$action"
    if ! grep -Fxq "$line" "$cron" 2>/dev/null; then
        printf '\n%s\n' "$line" >> "$cron"
        : > "$state/cron-added"
        /etc/init.d/cron reload || /etc/init.d/cron restart
    fi ;;
remove)
    [ -d "$state" ] || exit 0
    for f in $files; do
        dst=$(path_for "$f")
        if [ -f "$state/$f.sha" ]; then test -f "$dst" && test ! -L "$dst" && test "$(sha "$dst")" = "$(cat "$state/$f.sha")"; fi
    done
    if [ -f "$state/cron-added" ]; then
        if [ -f "$cron" ]; then
            tmp=$(mktemp /etc/crontabs/.mt3600be.XXXXXXXX)
            before=$(sha "$cron");awk -v job="$line" '$0 != job' "$cron" > "$tmp"
            test "$before" = "$(sha "$cron")" && mv "$tmp" "$cron" || { rm -f "$tmp";exit 1; }
            /etc/init.d/cron reload || /etc/init.d/cron restart
        fi
        rm -f "$state/cron-added"
    fi
    for f in $files; do
        dst=$(path_for "$f")
        [ -f "$state/$f.sha" ] || continue
        if [ -f "$state/$f.orig" ]; then
            case "$f" in *.sh) mode=755;; *) mode=644;; esac
            put "$state/$f.orig" "$dst" "$mode"
        else rm -f "$dst"; fi
        rm -f "$state/$f.orig" "$state/$f.sha"
    done
    if [ -f "$state/initial-catalog" ]; then
        if [ ! -L "$data" ] && cmp -s "$data" "$pkg/empty-catalog.json"; then rm -f "$data"; fi
        rm -f "$state/initial-catalog"
    fi
    rmdir "$state"
    refresh_menu
    echo '平台工具已撤销。正在使用的发布数据及分流选择保留在设备上。' ;;
*) exit 2 ;;
esac
