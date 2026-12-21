#!/bin/sh /etc/rc.common
# Set before networking. Uses a separate table independent of fw4 and PW2.
START=18
STOP=99
boot() {
    local result=0
    start || result=1
    # Restore a consistent release, slot and UCI before PassWall2 can load
    # its ACL. No service restart, network request or clock check here.
    if ! sh /usr/libexec/routing-rules/update-release.sh recover-boot;then
        logger -t routing-rules 'Cannot reconcile interrupted update. Check recovery before using PassWall2.'
        result=1
    fi
    # rcS runs before WAN, NTP and PassWall2. Never block their startup.
    if [ "$result" = 0 ] || [ -d /usr/share/routing-rules/.pending ];then
        /usr/libexec/routing-rules/check-scheduled.sh boot </dev/null >/dev/null 2>&1 &
    fi
    return "$result"
}
start() {
    /usr/libexec/routing-rules/engine/protect.sh sync
}
stop() {
    /usr/libexec/routing-rules/engine/protect.sh off
}
