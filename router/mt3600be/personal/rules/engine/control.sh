#!/bin/sh
# Atomic option and TCP changes. PW2 may regenerate /tmp; nodes and subscriptions stay put.
set -eu
umask 077
home=/usr/libexec/routing-rules/engine
guard=/tmp/mt3600be-routing
opts=/etc/mt3600be-routing/options.json
cfg=/etc/config/passwall2
test "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be
test "$(cat /etc/version.build)" = 1204
mode() { uci -q get 'passwall2.@global_forwarding[0].tcp_proxy_way'; }
sha(){ sha256sum "$1"|cut -d' ' -f1; }
copy(){
    local tmp
    test -f "$1" && test ! -L "$1" && test ! -L "$2" || return 1
    tmp=$(mktemp "${2%/*}/.mt-routing.XXXXXXXX") || return 1
    cp -p "$1" "$tmp" && mv -f "$tmp" "$2" || { rm -f "$tmp";return 1; }
}
test ! -L "$guard"
[ -d "$guard" ] || mkdir "$guard" || { [ -d "$guard" ] && [ ! -L "$guard" ]; }
chmod 700 "$guard"
action=${1:-status}
if [ "$action" = status ];then
    echo "tcp=$(mode)"
    lua "$home/options.lua" bits
    "$home/state.sh" info
    exit
fi
if [ "$action" = watch ] || [ "$action" = recover ];then
    case "$2" in "$guard"/apply.????????) :;;*)exit 2;;esac
    case "${2#"$guard"/apply.}" in *[!A-Za-z0-9]*) exit 2;;esac
    work=$2
    test ! -L "$work" && test ! -L "$work/pending" && test ! -L "$work/recovery" || exit 77
fi
if [ "$action" = watch ];then
    n=0
    while [ -s "$2/pending" ] && [ "$n" -lt 170 ]; do
        if ! kill -0 "$(cat "$2/pending")" 2>/dev/null;then break;fi
        sleep 2; n=$((n+1))
    done
    if [ -f "$2/pending" ];then exec "$home/control.sh" recover "$2";fi
    exit
fi
exec 8>/tmp/routing-rules-update.lock
if [ "$action" = recover ];then flock -w 300 8;else flock -n 8;fi
for mark in "$guard"/apply.????????/pending "$guard"/apply.????????/recovery;do
    if [ "$action" = recover ] && [ "${mark%/*}" = "$work" ];then continue;fi
    [ ! -e "$mark" ] && [ ! -L "$mark" ] || { echo recovery_unconfirmed >&2;exit 77; }
done
for mark in /usr/bin/.mt3600be-sing-box /tmp/mt3600be-core-hold;do
    [ ! -e "$mark" ] && [ ! -L "$mark" ] || { echo recovery_unconfirmed >&2;exit 77; }
done
if [ -e /usr/share/routing-rules/.pending ] || [ -L /usr/share/routing-rules/.pending ];then
    echo recovery_unconfirmed >&2
    exit 77
fi
release_guard(){
    local attempt
    for attempt in 1 2 3;do
        if "$home/gate.sh" off;then return 0;fi
        [ "$attempt" = 3 ] || sleep 1
    done
    echo transition_guard_unconfirmed >&2
    return 1
}
restart(){
    local i until_time
    "$home/protect.sh" sync || return 1
    timeout 175 /etc/init.d/passwall2 restart 8>&- 9>&- >"$work/restart.log" 2>&1 || return 1
    until_time=$(($(date +%s)+88))
    for i in $(seq 1 20);do
        [ "$(date +%s)" -lt "$until_time" ] || break
        if timeout 26 "$home/health.sh" >"$work/health.log" 2>&1;then return 0;fi
        sleep 2
    done
    return 1
}
rollback_ready(){
    "$home/state.sh" quiet || return 1
    # Check both files before reverting either. Do not restart over newer edits.
    cmp -s "$opts" "$work/after.json" || cmp -s "$opts" "$work/before.json" || return 1
    if [ -e "$work/mode" ];then
        cmp -s "$cfg" "$work/mode" || cmp -s "$cfg" "$work/before"
    elif [ -f "$work/before" ];then cmp -s "$cfg" "$work/before";fi
}
rollback(){
    if [ -e "$work/mode" ];then
        if cmp -s "$cfg" "$work/mode";then copy "$work/before" "$cfg" || return 1
        elif ! cmp -s "$cfg" "$work/before";then return 1;fi
    elif [ -f "$work/before" ];then cmp -s "$cfg" "$work/before" || return 1;fi
    if cmp -s "$opts" "$work/after.json";then copy "$work/before.json" "$opts" || return 1
    elif ! cmp -s "$opts" "$work/before.json";then return 1;fi
    restart && cmp -s "$opts" "$work/before.json" &&
        { [ ! -f "$work/before" ] || cmp -s "$cfg" "$work/before"; }
}
restore(){
    # Keep pending visible until the entire rollback is verified. If a worker
    # dies mid-restart, the watchdog can repeat the idempotent rollback.
    if rollback_ready;then
        # An explicit retry may be later than the original guard's timeout.
        if [ "$action" = recover ] && ! "$home/gate.sh" on;then
            echo transition_guard_unconfirmed;return 78
        fi
        if rollback && rm -f "$work/pending" "$work/recovery";then return 0;fi
    fi
    if [ -f "$work/pending" ];then mv -f "$work/pending" "$work/recovery" || :;fi
    echo "Recovery needs review: $work" >&2
    echo recovery_unconfirmed
    return 77
}
if [ "$action" = recover ];then
    [ -f "$work/pending" ] || [ -f "$work/recovery" ] || exit 0
    restore || exit $?
    release_guard || exit 78
    rm -rf "$work"
    echo restored
    exit 0
fi
# The watchdog owns the guard until rollback has finished.
if [ -e /tmp/rr2-mt3600be-gate ];then release_guard || exit 78;fi
"$home/state.sh" integrity || { echo mismatch;exit 1; }
"$home/state.sh" quiet || { echo pending;exit 1; }
test -s /usr/share/routing-rules/current/active-slot
test "$(uci -q get 'passwall2.@global_app[0].sing_box_file')" = "$home/launch.sh"
case "$action" in
    apply) bits=$2; tcp=$3; rev=$4 ;;
    redirect|tproxy) bits=$(lua "$home/options.lua" bits);tcp=$action;rev=$("$home/state.sh" rev) ;;
    *) exit 2 ;;
esac
case "$tcp" in redirect|tproxy) ;; *) exit 2;;esac
test "$rev" = "$("$home/state.sh" rev)" || { echo stale;exit 1; }
work=$(mktemp -d "$guard/apply.XXXXXXXX")
armed=0; gated=0
finish(){
    rc=$?
    trap - EXIT
    trap ':' INT TERM HUP
    set +e
    keep=0
    if [ "$armed" = 1 ];then
        restore || { rc=$?;keep=1; }
    fi
    if [ "$gated" = 1 ] && [ "$keep" = 0 ];then
        if ! release_guard;then rc=78
        elif [ "$armed" = 1 ];then echo restored;fi
    fi
    if [ "$keep" = 0 ] && [ -x "$home/prune.sh" ];then
        "$home/prune.sh" pending || echo 'Pending filter cleanup deferred' >&2
    fi
    if [ "$keep" = 0 ];then rm -rf "$work";fi
    exit "$rc"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM
cp -p "$opts" "$work/before.json"
lua "$home/options.lua" encode "$bits" >"$work/after.json"
balanced=$(lua "$home/options.lua" get balanced_filter "$work/after.json")
phishing=$(lua "$home/options.lua" get phishing_active "$work/after.json")
if [ "$balanced" = 1 ] || [ "$phishing" = 1 ];then
    root=/usr/share/routing-rules/current
    slot=$(cat "$root/active-slot")
    case "$slot" in a|b) ;; *) exit 1;; esac
    if [ "$balanced" = 1 ];then "$home/pack.sh" filters-prepare "$root/release" "$root/slot-$slot" >/dev/null;fi
    if [ "$phishing" = 1 ];then
        phish=$("$home/pack.sh" phishing-prepare "$root/release" "$root/slot-$slot")
        if [ "$(lua "$home/options.lua" get phishing_active)" = 0 ];then
            lua "$home/filters.lua" filter-fresh "$phish/index.json" "$root/slot-$slot/index.json"
        fi
    fi
fi
old=$(mode)
cp -p "$cfg" "$work/before"
if [ "$old" != "$tcp" ];then
    case "$old" in tproxy|redirect) ;; *)exit 1;;esac
    test "$(grep -c '^[[:space:]]*option[[:space:]]*tcp_proxy_way[[:space:]]' "$cfg")" = 1
    sed "/^[[:space:]]*option[[:space:]]*tcp_proxy_way[[:space:]]/s/'$old'/'$tcp'/" "$cfg" > "$work/mode"
    sed "/^[[:space:]]*option[[:space:]]*tcp_proxy_way[[:space:]]/s/'$tcp'/'$old'/" "$work/mode" >"$work/inverse"
    cmp -s "$work/inverse" "$cfg" && ! cmp -s "$work/mode" "$cfg" || exit 1
fi
if [ -s "$guard/prepared" ] && sha256sum -c "$guard/prepared" >/dev/null 2>&1;then
    test "$(lua "$home/bridge.lua" preview "$guard/native.json" "$work/dry.json" "$bits")" = engine
    /usr/bin/sing-box check -c "$work/dry.json" >"$work/test.log" 2>&1
else
    # A failed TCP switch must still be recoverable without a running core.
    test "$action" = redirect || { echo inactive; exit 1; }
fi
"$home/protect.sh" check
test "$rev" = "$("$home/state.sh" rev)" && "$home/state.sh" quiet || { echo stale;exit 1; }
gated=1
"$home/gate.sh" on
echo "$$" > "$work/pending"
nohup setsid "$home/control.sh" watch "$work" 8>&- 9>&- </dev/null >"$work/watch.log" 2>&1 &
armed=1
copy "$work/after.json" "$opts"
if [ -f "$work/mode" ];then
    cmp -s "$work/before" "$cfg"
    copy "$work/mode" "$cfg"
fi
test "$(mode)" = "$tcp"
restart || exit 1
test "$bits" = "$(lua "$home/options.lua" bits)"
test "$(mode)" = "$tcp"
rm -f "$work/pending"
armed=0
gated=0
release_guard || exit 78
echo 'verified'
