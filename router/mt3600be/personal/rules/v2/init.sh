#!/bin/sh /etc/rc.common
# Set before networking. Uses a separate table independent of fw4 and PW2.
START=18
STOP=99
start() {
    /usr/libexec/routing-rules/v2/protect.sh sync
}
stop() {
    /usr/libexec/routing-rules/v2/protect.sh off
}
