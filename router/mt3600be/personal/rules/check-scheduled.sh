#!/bin/sh
# Keep the original exit code and emit a small operational result to syslog.
umask 077
status=/tmp/mt3600be-routing
note() {
    [ ! -L "$status" ] || return
    mkdir -p "$status"
    printf '%s %s\n' "$(date +%s)" "$1" > "$status/scheduled.next"
    mv -f "$status/scheduled.next" "$status/scheduled"
}
node=$(uci -q get 'passwall2.@global[0].node' || :)
if [ "$(uci -q get 'passwall2.@global[0].enabled' || :)" != 1 ] ||
   [ "$(uci -q get 'passwall2.@global_app[0].sing_box_file' || :)" != /usr/libexec/routing-rules/v2/launch.sh ] ||
   [ "$(uci -q get "passwall2.$node.type" || :)" != sing-box ] ||
   ! /usr/libexec/routing-rules/v2/state.sh integrity ||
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
else
    note failed
    logger -t routing-rules "Scheduled check failed ($code). Verify the installed release."
fi
exit "$code"
