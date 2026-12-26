#!/bin/sh /etc/rc.common
# Set before networking. Uses a separate table independent of fw4 and PW2.
START=18
STOP=99
boot() {
    local result=0
    # An interrupted trial must roll back before any ACL is regenerated.
    if [ -e /usr/bin/.mt3600be-sing-box ] || [ -L /usr/bin/.mt3600be-sing-box ];then
        if ! /usr/libexec/routing-rules/engine/core-slot.sh recover;then
            logger -t routing-rules 'Unconfirmed core update. Preserved files for manual recovery.'
            result=1
        fi
    fi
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
    local engine=/usr/libexec/routing-rules/engine
    # Run before PassWall2 even if WAN, time or the rule feed is unavailable.
    # A guard failure must not prevent transaction recovery or LAN protection.
    if [ "$(uci -q get 'passwall2.@global_app[0].sing_box_file')" = "$engine/launch.sh" ];then
        "$engine/entry-guard.sh" on ||
            logger -t routing-rules 'Launcher not write-protected. Check adapter before any component update.'
    fi
    /usr/libexec/routing-rules/engine/protect.sh sync
}
stop() {
    /usr/libexec/routing-rules/engine/protect.sh off
}
