#!/bin/sh
# Keep the original exit code and emit a small operational result to syslog.
umask 077
node=$(uci -q get 'passwall2.@global[0].node' || :)
if [ "$(uci -q get 'passwall2.@global[0].enabled' || :)" != 1 ] ||
   [ -z "$node" ] || [ "$(uci -q get "passwall2.$node.protocol" || :)" != _shunt ] ||
   [ "$(uci -q get "passwall2.$node.shunt_group" || :)" != CN ]; then
    logger -t routing-rules 'Deferred until the CN shunt is active.'
    exit 0
fi
log=$(mktemp /tmp/routing-rules-log.XXXXXXXX) || exit 1
trap 'rm -f "$log"' EXIT
trap 'exit 1' HUP INT TERM
sh /usr/libexec/routing-rules/update-release.sh update > "$log" 2>&1
code=$?
if [ "$code" -eq 0 ]; then logger -t routing-rules "Scheduled check succeeded: $(tail -n 1 "$log")"
else logger -t routing-rules "Scheduled check failed ($code): $(tail -n 1 "$log")"
fi
exit "$code"
