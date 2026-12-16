#!/bin/sh
# Replace only the old factory job. Keep unrelated and custom cron entries.
set -eu
umask 077
root=/etc/mt3600be-routing
cron=/etc/crontabs/root
job=/usr/libexec/routing-rules/check-scheduled.sh
prior="47 10,22 * * * $job"
once="0 14 * * * $job daily"
line="0 * * * * $job daily"
test ! -L "$cron" && test ! -L "$root/cron-added" && test -d /etc/crontabs || exit 1
case "$1" in check) exit 0;;enable) ;;*)exit 2;;esac
exec 6>/tmp/mt3600be-routing-cron.lock
flock -n 6
if [ -f "$cron" ];then
    if awk -v prior="$prior" -v once="$once" -v job="$job" -v line="$line" '
        $0 !~ /^[ \t]*#/ && index($0,job) && $0!=prior && $0!=once && $0!=line {custom=1}
        END{exit !custom}' "$cron";then exit 0;fi
    if grep -qxF "$line" "$cron" && ! grep -qxF "$prior" "$cron" && ! grep -qxF "$once" "$cron" &&
        [ "$(grep -cxF "$line" "$cron")" -eq 1 ];then exit 0;fi
fi
temp=$(mktemp /etc/crontabs/.schedule.XXXXXXXX)
trap 'rm -f "$temp"' EXIT
if [ -f "$cron" ];then
    awk -v prior="$prior" -v once="$once" -v job="$line" '$0!=prior && $0!=once && $0!=job' "$cron" >"$temp"
fi
printf '%s\n' "$line" >>"$temp"
: >"$root/cron-added"
mv -f "$temp" "$cron"
/etc/init.d/cron reload 6>&- || /etc/init.d/cron restart 6>&-
