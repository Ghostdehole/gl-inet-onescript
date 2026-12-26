#!/bin/sh
# Only for an already healthy adapter. Neither the launcher nor the
# PassWall2 package owns the downloaded sing-box executable.
set -eu
umask 077
base=$(CDPATH= cd "$(dirname "$0")/.." && pwd -P)
home=/usr/libexec/routing-rules/engine
real=/usr/bin/sing-box
pkg=$base/personal/packages/sing-box
want=64063d770d2d366090b59e7f66b80f4c30c8f63b7e6a17620ccfe3723972ba74
old=06e34794f5f14a7c5997c61242fef8fe3749b218521901ffaf2cda36f48ff915
cfg=/tmp/etc/passwall2/acl/acl_default.json
hold=/tmp/mt3600be-core-hold
fail(){ echo "$1" >&2;exit 1; }
single(){ [ -f "$1" ] && [ ! -L "$1" ] && [ "$(ls -ldn "$1" | awk '{print $2}')" = 1 ]; }
sha(){ sha256sum "$1" | cut -d' ' -f1; }
clean(){
    for mark in /usr/share/routing-rules/.pending /tmp/rr2-mt3600be-gate;do
        [ ! -e "$mark" ] && [ ! -L "$mark" ] || return 1
    done
    "$home/state.sh" quiet
}
running(){
    local pid
    for pid in $(pidof sing-box 2>/dev/null);do
        if tr '\000' '\n' <"/proc/$pid/cmdline" | grep -Fxq "$cfg" &&
            [ "/proc/$pid/exe" -ef "$real" ];then return 0;fi
    done
    return 1
}
healthy(){
    test "$(uci -q get 'passwall2.@global_app[0].sing_box_file')" = "$home/launch.sh" &&
        test -s /usr/share/routing-rules/current/active-slot &&
    "$home/entry-guard.sh" status && "$home/state.sh" integrity &&
        running && timeout 40 "$home/health.sh" >/dev/null 2>&1
}
refresh_version(){
    # The upstream version cache key describes the immutable *launcher*,
    # not the replaced executable. Invalidate only that one volatile entry.
    local dir=/tmp/etc/passwall2_tmp key
    [ -d "$dir" ] && [ ! -L "$dir" ] || return 0
    key=$(ENTRY="$home/launch.sh" lua -e '
        local s=assert(require("nixio.fs").stat(os.getenv("ENTRY")))
        print(table.concat({s.dev,s.ino,s.size,s.mtime,s.ctime},"_"))
    ') || return 1
    case "$key" in ''|*[!0-9_]*) return 1;; esac
    if single "$dir/binver_$key";then rm -f "$dir/binver_$key";fi
}
restart(){
    local n
    refresh_version || echo '未刷新临时版本显示，请用 sing-box version 核对。' >&2
    "$home/protect.sh" sync || return 1
    timeout 155 /etc/init.d/passwall2 restart 7>&- 8>&- 9>&- >"$work/log" 2>&1 || return 1
    # Budget both the candidate and the rollback within the 12-minute gate.
    for n in 1 2 3;do
        sleep 2
        if healthy;then return 0;fi
    done
    return 1
}
undo(){
    local result
    result=$("$home/core-slot.sh" recover) || return 1
    [ "$(sha "$real")" = "$old" ] || return 1
    if [ "$result" = restored ];then restart;fi
}
finish(){
    local code=$? keep=0
    trap - EXIT
    trap '' INT TERM HUP
    set +e
    if [ "$swapping" = 1 ];then
        code=1
        if undo;then echo '已保留或恢复原 sing-box。' >&2
        else keep=1;echo '未能确认恢复结果，保留限时保护。请检查核心状态和启动日志。' >&2;fi
    fi
    if [ "$gated" = 1 ] && [ "$keep" = 0 ];then
        "$home/gate.sh" off || "$home/gate.sh" off || { keep=1;code=1; }
    fi
    if [ "$held" = 1 ] && [ "$keep" = 0 ];then rmdir "$hold" || code=1;fi
    rm -f "$work/log";rmdir "$work" || code=1
    exit "$code"
}
[ "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be ] &&
    [ "$(cat /etc/version.build)" = 1204 ] || fail '仅适用已验收固件。'
for lock in /tmp/mt3600be-rule-tools.lock /tmp/routing-rules-update.lock;do test ! -L "$lock";done
exec 9</lib/apk
exec 7>/tmp/mt3600be-rule-tools.lock
exec 8>/tmp/routing-rules-update.lock
flock -n 9 && flock -n 7 && flock -n 8 || fail '另一个安装或更新任务正在运行。'
clean || fail '请先完成待应用的配置或更新。'
[ ! -e "$hold" ] && [ ! -L "$hold" ] && [ ! -e /usr/bin/.mt3600be-sing-box ] && [ ! -L /usr/bin/.mt3600be-sing-box ] ||
    fail '仍有未完成的核心切换，先核查恢复状态。'
single "$pkg" && [ -x "$pkg" ] && [ "$(sha "$pkg")" = "$want" ] || fail '发行包核心校验失败。'
single "$real" && [ -x "$real" ] || fail '请保留自定义核心，无法安全升级。'
current=$(sha "$real")
case "$current" in "$old"|"$want") ;; *) fail '仅支持已验证的 1.14.9 到 1.14.11，保留当前核心。' ;; esac
healthy || fail '请先更新分流增强并确认启动入口已保护、代理运行正常。'
if [ "$current" = "$want" ];then echo 'sing-box 1.14.11 已运行。';exit 0;fi
before=$(sha /etc/config/passwall2)
test -n "$before"
timeout 45 "$pkg" check -c "$cfg" >/dev/null 2>&1 || fail '新核心未通过当前配置预检，保留当前版本。'
"$home/gate.sh" check
swapping=0; gated=0; held=0
work=$(mktemp -d /tmp/mt-core.XXXXXXXX)
trap finish EXIT
trap 'exit 1' HUP INT TERM
swapping=1
"$home/core-slot.sh" stage "$pkg" || fail '无法原子暂存新核心，请检查空间和文件系统。'
clean && "$home/entry-guard.sh" status && running &&
    [ "$(sha "$real")" = "$old" ] && [ "$(sha /etc/config/passwall2)" = "$before" ] ||
    fail '运行状态有变，已取消升级。'
mkdir -m 700 "$hold"
held=1
gated=1
"$home/gate.sh" on
"$home/core-slot.sh" activate
restart && [ "$(sha /etc/config/passwall2)" = "$before" ] || fail '新核心验收失败，正在恢复。'
trap '' HUP INT TERM
"$home/core-slot.sh" commit
swapping=0
"$home/gate.sh" off || "$home/gate.sh" off || fail '新核心已通过，未能确认限时保护解除。'
gated=0
echo 'sing-box 1.14.11 已通过启动、DNS 和透明转发检查。'
