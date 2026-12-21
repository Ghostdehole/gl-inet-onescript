#!/bin/sh
# Keep the original exit code and emit a small operational result to syslog.
umask 077
status=/tmp/mt3600be-routing
base=/usr/share/routing-rules
enabled(){
    grep -qxF '0 * * * * /usr/libexec/routing-rules/check-scheduled.sh daily' /etc/crontabs/root 2>/dev/null &&
        [ ! -e "$base/paused" ]
}
due(){
    # UTC 06:00 = Beijing 14:00. Before that, catch up yesterday's edition.
    now=$(date +%s) || return 1
    [ "$now" -ge 1767225600 ] || return 1
    first=$(( (now-21600)/86400*86400+21600 ))
    day=$(date -u -d "@$((now-21600))" +%Y-%m-%d) || return 1
    prior_day=$(date -u -d "@$((now-21600-86400))" +%Y-%m-%d) || return 1
    # 06:53 Beijing is 22:53 UTC on the preceding date. A missed check
    # may catch up yesterday, but must not install today's build before 14:00.
    boundary=T22:53:00Z
    cutoff="$prior_day$boundary"
    next_cutoff="$day$boundary"
}
note() {
    local scratch
    [ ! -L "$status" ] || return
    [ -d "$status" ] || mkdir "$status" || return 1
    scratch=$(mktemp "$status/.scheduled.XXXXXXXX") || return 1
    printf '%s %s\n' "$(date +%s)" "$1" > "$scratch" &&
        mv -f "$scratch" "$status/scheduled" || { rm -f "$scratch";return 1; }
}
if [ "${1:-}" = boot ];then
    # A restored transaction needs a health check even if automatic rule
    # downloads are paused or no factory cron entry is installed.
    if [ -d "$base/.pending" ];then
        sleep 90 || exit 1
        if sh /usr/libexec/routing-rules/update-release.sh confirm-boot;then
            note restored
            logger -t routing-rules 'Interrupted update recovered and verified after boot.'
        else
            if [ "$?" -eq 78 ];then
                note guard
                logger -t routing-rules 'Temporary transition guard cleanup failed after boot. Check LAN and DNS.'
                exit 78
            fi
            note recovery
            logger -t routing-rules 'Interrupted update recovery unconfirmed. Check PassWall2.'
            exit 77
        fi
    else
        enabled || exit 0
        sleep 90 || exit 1
    fi
    for i in $(seq 1 16);do
        enabled || exit 0
        if due && pidof sing-box >/dev/null && ip -4 route show default | grep -q '^default ';then
            exec sh "$0" daily
        fi
        sleep 15 || exit 1
    done
    note deferred
    exit 0
fi
if [ "${1:-}" = daily ];then
    enabled && due || exit 0
    exec 5>/tmp/mt3600be-routing-schedule.lock
    flock -n 5 || exit 0
    # Keep only the scheduler lock between attempts. Both retries use the
    # original wall clock, regardless of how long a transfer took.
    enabled && due || exit 0
    tick=$now
    while :;do
        target=$cutoff
        started=$first
        live=$(readlink "$base/current" || :)
        if [ -n "$live" ] && [ -s "$base/current/release" ];then
            # Honor a completed check from before the clock change on the
            # same day and receipt. Never translate a blocked/failed marker.
            case "$(cat "$base/daily-state" 2>/dev/null)" in
                "$target $live"|"${day}T05:30:00Z $live") exit 0 ;;
            esac
        fi
        RR_RELEASE_AFTER="$target" RR_RELEASE_BEFORE="$next_cutoff" sh "$0" attempt 5>&-
        code=$?
        case "$code" in 77|78|79) exit "$code";;esac
        enabled && due || exit "$code"
        # A boot catch-up for yesterday can hold this lock across today's
        # cron tick. Take responsibility for the new batch before releasing it.
        if [ "$first" -gt "$started" ];then tick=$now;continue;fi
        [ "$first" = "$started" ] || exit "$code"
        [ "$code" -eq 75 ] || exit "$code"
        if [ "$tick" -lt "$((first+900))" ] && [ "$now" -le "$((first+900))" ];then next=$((first+900))
        elif [ "$tick" -lt "$((first+1800))" ] && [ "$now" -le "$((first+1800))" ];then next=$((first+1800))
        else break;fi
        if [ "$now" -gt "$tick" ];then tick=$now;fi
        delay=$((next-tick))
        note waiting
        logger -t routing-rules "No complete daily release, retry in $delay seconds."
        if [ "$delay" -gt 0 ];then sleep "$delay" || exit 1;fi
        enabled && due || exit 0
        [ "$first" -ge "$started" ] || exit 0
        tick=$next
        if [ "$now" -gt "$tick" ];then tick=$now;fi
    done
    note waiting
    logger -t routing-rules 'Kept verified rules. Will try at the next hour.'
    exit 1
fi
node=$(uci -q get 'passwall2.@global[0].node' || :)
if [ "$(uci -q get 'passwall2.@global[0].enabled' || :)" != 1 ] ||
   [ "$(uci -q get 'passwall2.@global_app[0].sing_box_file' || :)" != /usr/libexec/routing-rules/engine/launch.sh ] ||
   [ "$(uci -q get "passwall2.$node.type" || :)" != sing-box ] ||
   ! /usr/libexec/routing-rules/engine/state.sh integrity ||
   [ -z "$node" ] || [ "$(uci -q get "passwall2.$node.protocol" || :)" != _shunt ] ||
   [ "$(uci -q get "passwall2.$node.shunt_group" || :)" != CN ]; then
    note deferred
    logger -t routing-rules 'Deferred until the verified sing-box adapter and CN shunt are active.'
    exit 0
fi
log=$(mktemp /tmp/routing-rules-log.XXXXXXXX) || exit 1
trap 'rm -f "$log"' EXIT
trap 'exit 1' HUP INT TERM
sh /usr/libexec/routing-rules/update-release.sh update > "$log" 2>&1
code=$?
if [ "$code" -eq 0 ]; then
    if [ -f /usr/share/routing-rules/paused ];then note paused;else note success;fi
    logger -t routing-rules 'Scheduled check succeeded.'
elif [ "$code" = 77 ];then
    note recovery
    logger -t routing-rules 'Recovery unconfirmed. Check PassWall2 and the installed release immediately.'
elif [ "$code" = 78 ];then
    note guard
    logger -t routing-rules 'Temporary transition guard cleanup failed. Check LAN and DNS.'
elif [ "$code" = 79 ];then
    note restored
    logger -t routing-rules 'Activation failed. Previous configuration restored and verified.'
elif [ "$code" = 75 ] && [ "${1:-}" = attempt ];then
    note waiting
elif [ "$code" = 76 ] && [ "${1:-}" = attempt ];then
    note blocked
    logger -t routing-rules 'Skipped an edition that previously failed activation.'
else
    note failed
    logger -t routing-rules "Scheduled check failed ($code). Verify the installed release."
fi
exit "$code"
