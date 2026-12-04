#!/bin/sh
# Download and verify the pinned release for this device.
set -eu
umask 077
release=mt3600be-op25-v1.4.1
archive=mt3600be-op25-1.4.1.tar.gz
archive_sha=7cbfcef2ec014c8f5f0adf7a78f356d649c6d15aa609e00e3fed1d33e5ec9424
upstream=ff7ddd1e4059506e42679722e7d9d8b886ea593a
upstream_sha=b62f28f137586bb20cf1066a20d83dddf8256047257fd273b5ee3f8b215911be
repo=https://github.com/Ghostdehole/gl-inet-onescript
mode=${1:-menu}
die() { printf '%s\n' "$*" >&2; exit 1; }
[ "$#" -le 1 ] || die '用法：sh main.sh [check|all|luci-fixes|组件名|uninstall-页面补丁名|legacy]'
case "$mode" in
    menu|check|argon|glinjector|glinjector-upstream|rollback-glinjector|istore|quickstart|quickstart-menu-fix|passwall2|luci-fixes|interfaces-fix|channel-fix|firewall-view-fix|view-cache-fix|all|legacy) ;;
    uninstall-interfaces-fix|uninstall-channel-fix|uninstall-firewall-view-fix|uninstall-view-cache-fix|uninstall-quickstart-menu-fix) ;;
    hosts-fix|uninstall-hosts-fix|gl-login-fix|uninstall-gl-login-fix|rule-tools|rules-subscribe|uninstall-rule-tools|dns-fix|uninstall-dns-fix) ;;
    *) die '未知选项。' ;;
esac

model=''
for path in /proc/gl-hw-info/model /tmp/sysinfo/board_name /tmp/sysinfo/model; do
    if [ -r "$path" ]; then model="$model $(cat "$path")"; fi
done
if [ -z "$model" ]; then die '请在路由器的 SSH 终端运行。'; fi
target=0
case "$(printf '%s' "$model" | tr 'A-Z' 'a-z')" in
    *mt3600be*)
        if grep -Eq "^DISTRIB_RELEASE=['\"]?25\." /etc/openwrt_release 2>/dev/null; then target=1; fi ;;
esac
if [ "$target" = 0 ]; then
    case "$mode" in
        menu|legacy) mode=legacy ;;
        *) die '此选项只适用于 GL-MT3600BE 原厂 OP25 固件。' ;;
    esac
fi
if [ "$target" = 1 ] && [ "$mode" = legacy ]; then
    die '当前设备应使用 MT3600BE OP25 适配入口。'
fi

run_local() {
    if [ "$mode" = menu ]; then sh "$1"; else sh "$1" "$mode"; fi
}
stage=$(mktemp -d /tmp/gl-onescript.XXXXXXXX)
cleanup() {
    case "$stage" in /tmp/gl-onescript.????????) rm -rf -- "$stage" ;; esac
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
fetch() {
    curl -q -fLsS --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 180 --retry 2 "$1" -o "$2"
}
if [ "$mode" = legacy ]; then
    fetch "https://raw.githubusercontent.com/Ghostdehole/gl-inet-onescript/$upstream/main.sh" "$stage/launcher" ||
        fetch "https://cafe.cpolar.cn/wkdaily/gl/raw/commit/$upstream/main.sh" "$stage/launcher"
    (cd "$stage" && printf '%s  launcher\n' "$upstream_sha" | sha256sum -c -)
    sh "$stage/launcher"
else
    fetch "$repo/releases/download/$release/$archive" "$stage/$archive"
    (cd "$stage" && printf '%s  %s\n' "$archive_sha" "$archive" | sha256sum -c -)
    tar -xzf "$stage/$archive" -C "$stage"
    run_local "$stage/mt3600be/install.sh"
fi
