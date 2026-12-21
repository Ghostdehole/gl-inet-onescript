#!/bin/sh
# RPC handlers only enqueue bounded actions. Raw service output stays in a private RAM file.
set -eu
umask 077
home=/usr/libexec/routing-rules/engine
dir=/tmp/mt3600be-routing
test ! -L "$dir"
[ -d "$dir" ] || mkdir "$dir" || { [ -d "$dir" ] && [ ! -L "$dir" ]; }
chmod 700 "$dir"
case "$1" in
queue)
    op=$2;rev=$3;bits=$4;mode=$5
    case "$op" in apply|check|install|update|rollback|resume) ;;*)exit 2;;esac
    case "$rev" in *[!0-9a-f]*)exit 2;;esac
    test "${#rev}" = 24
    lua "$home/options.lua" encode "$bits" >/dev/null || exit 2
    case "$mode" in redirect|tproxy) ;;*)exit 2;;esac
    exec 9>"$dir/submit.lock";flock -n 9 || { echo busy;exit; }
    if [ -e /usr/share/routing-rules/.pending ] || [ -L /usr/share/routing-rules/.pending ];then
        echo recovery;exit
    fi
    [ "$rev" = "$("$home/state.sh" rev)" ] || { echo stale;exit; }
    "$home/state.sh" quiet || { echo pending;exit; }
    id=$(head -c 24 /dev/urandom|sha256sum|cut -c1-16)
    printf '%s %s running %s -\n' "$id" "$op" "$(date +%s)" >"$dir/job.next"
    mv -f "$dir/job.next" "$dir/job"
    nohup setsid "$home/jobs.sh" work "$op" "$rev" "$bits" "$mode" "$id" </dev/null >"$dir/worker.log" 2>&1 &
    echo "$id"
    ;;
work)
    op=$2;rev=$3;bits=$4;mode=$5;id=$6
    log=$(mktemp "$dir/run.XXXXXXXX")
    code=failed
    finish(){
        trap - EXIT INT HUP TERM
        target=$(sed -nE 's/^.*(rules-[0-9]{12}-[a-f0-9]{12}).*$/\1/p' "$log" | tail -1)
        if [ "$code" = failed ];then
            if grep -qF 'transition_guard_unconfirmed' "$log";then code=guard
            elif grep -qE 'recovery_unconfirmed|recovery is unconfirmed' "$log";then code=recovery
            elif grep -qE '^restored$|restored and running again' "$log";then code=restored
            elif grep -qE '^stale$|concurrent|Unapplied|New user edits' "$log";then code=stale
            elif grep -q 'transaction is running' "$log";then code=busy
            elif grep -qE 'Published priority (crosses|conflicts)|reordered anchor' "$log";then code=priority
            elif grep -viE '^Verified .*download|^Native: (direct|local proxy) OK ' "$log" |
                grep -qiE 'download|keeping installed|no usable|network|current version retained';then code=download;fi
        fi
        printf '%s %s %s %s %s\n' "$id" "$op" "$code" "$(date +%s)" "${target:--}" >"$dir/job.next"
        mv -f "$dir/job.next" "$dir/job"
        logger -t routing-rules "LuCI $op $code"
        rm -f "$log"
    }
    trap finish EXIT
    trap 'exit 1' HUP TERM INT
    [ "$rev" = "$("$home/state.sh" rev)" ] || { code=stale;exit 1; }
    "$home/state.sh" integrity || exit 1
    case "$op" in
        apply) "$home/control.sh" apply "$bits" "$mode" "$rev" 9>&- >"$log" 2>&1 ;;
        check|install|update|rollback|resume)
            if [ "$op" = install ];then "$home/schedule.sh" check;fi
            "$home/../update-release.sh" "$op" 9>&- >"$log" 2>&1
            if [ "$op" = install ];then
                "$home/schedule.sh" enable || { code=schedule;exit 1; }
            fi
            if grep -q '^Already current:' "$log";then code=current;exit 0;fi
            ;;
        *) exit 2 ;;
    esac
    code=success ;;
*) exit 2;;
esac
