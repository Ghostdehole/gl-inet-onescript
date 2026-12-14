#!/bin/sh
# Only own a line created by this installer. Retain existing custom intervals.
set -eu
umask 077
root=/etc/mt3600be-routing
cron=/etc/crontabs/root
job=/usr/libexec/routing-rules/check-scheduled.sh
test ! -L "$cron" && test ! -L "$root/cron-added" && test -d /etc/crontabs || exit 1
case "$1" in check) exit 0;;enable) ;;*)exit 2;;esac
exec 6>/tmp/mt3600be-routing-cron.lock
flock -n 6
if [ -f "$cron" ] && grep -E "^[[:space:]]*[^#[:space:]].* $job([[:space:]]|$)" "$cron" >/dev/null;then exit 0;fi
printf '\n47 10,22 * * * %s\n' "$job" >>"$cron"
: >"$root/cron-added"
/etc/init.d/cron reload 6>&- || /etc/init.d/cron restart 6>&-
