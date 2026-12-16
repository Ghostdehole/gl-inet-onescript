#!/bin/sh /etc/rc.common
# Set before networking. Uses a separate table independent of fw4 and PW2.
START=18
STOP=99
boot() {
    start || return 1
    # rcS runs before WAN, NTP and PassWall2. Never block their startup.
    /usr/libexec/routing-rules/check-scheduled.sh boot </dev/null >/dev/null 2>&1 &
}
start() {
    /usr/libexec/routing-rules/engine/protect.sh sync
}
stop() {
    /usr/libexec/routing-rules/engine/protect.sh off
}
