#!/bin/sh
# Restore only the orphaned LuCI route shipped in GL build 1204.
set -eu
umask 077
base=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd)
dir=/www/luci-static/resources/view/network
view=$dir/hosts.js
state=/usr/libexec/mt3600be-hosts
control=$state/install.sh
menu=/usr/share/luci/menu.d/luci-mod-network.json
previous=3c0d67a5cd94fa80f00ba7a9f212e2d4ec46524685dca8fdaca556f70ef6526e
previous_control=56deef4aad371e9352cd355b6d82004ce6f7b1281d41e5d01555e31b5d8b631e
expected=73c2d9480e43ee7e44adc240627bac3ea213ce74b88d53521b1154fc3975a2ab
stockdns=a3df0bffa41a4028180efe1940a636993cc683beb8bad57ead6b1be0520323d8
regular() { [ -f "$1" ] && [ ! -L "$1" ]; }
present() { [ -e "$1" ] || [ -L "$1" ]; }
hash() { sha256sum "$1" | cut -d' ' -f1; }
fail() { echo "$*" >&2; exit 1; }
unsupported() { echo "$*" >&2; exit 3; }
action=${1:-status}
case "$action" in install|status|check|uninstall) ;; *) fail 'usage: install.sh install|status|check|uninstall';; esac
[ "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be ] && [ "$(cat /etc/version.build)" = 1204 ] ||
    unsupported 'Unrecognized hardware or firmware'
case "$action" in
    install|uninstall) [ "$(id -u)" = 0 ] || fail 'Root required'
        exec 8< "$dir"; flock -n 8 || fail 'Another view installation is in progress';;
esac
if present "$state"; then [ -d "$state" ] && [ ! -L "$state" ] || fail 'Unexpected state path'; fi
if present "$control"; then
    regular "$control" && { cmp -s "$control" "$base/install.sh" || [ "$(hash "$control")" = "$previous_control" ]; } ||
        fail 'Changed hosts-fix control'
fi
for alt in "$view.gz" "$view.br"; do present "$alt" && unsupported 'Unexpected alternate LuCI asset'; done
current=absent
if present "$view"; then
    regular "$view" && regular "$control" ||
        unsupported 'A different or unmanaged hostname view is already present'
    current=$(hash "$view")
    case "$current" in "$previous"|"$expected") :;; *) unsupported 'Unrecognized hostname view';; esac
    case "$action:$current" in
        status:*|check:"$expected") echo 'Hostname mappings view installed'; exit 0;;
        install:"$expected") if cmp -s "$control" "$base/install.sh"; then exit 0; fi;;
    esac
fi
if [ "$action" = uninstall ]; then
    if regular "$control"; then
        if present "$view"; then rm "$view"; fi
        rm "$control"; rmdir "$state"
    fi
    echo 'Hostname view uninstalled'; exit 0
fi
[ "$action" != check ] || exit 1
[ "$action" != status ] || { echo 'Hostname view absent'; exit 0; }
regular "$menu" && [ "$(jsonfilter -i "$menu" -e '@["admin/network/hosts"].action.path')" = network/hosts ] ||
    unsupported 'No matching hostname menu entry'
regular "$dir/dns.js" && [ "$(hash "$dir/dns.js")" = "$stockdns" ] || unsupported 'Unrecognized native DNS view'
regular "$base/hosts.js" && [ "$(hash "$base/hosts.js")" = "$expected" ] || fail 'Invalid release asset'
tmp=$(mktemp "$dir/.mt3600be-hosts.XXXXXXXX")
ctl=''
cleanup() { rm -f "$tmp"; if [ -n "$ctl" ]; then rm -f "$ctl"; fi; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
cat "$base/hosts.js" > "$tmp"; chmod 644 "$tmp"
[ "$(hash "$tmp")" = "$expected" ] || fail 'View checksum changed'
if [ ! -d "$state" ]; then mkdir -m 700 "$state"; fi
if ! cmp -s "$control" "$base/install.sh"; then
    ctl=$(mktemp "$state/.install.XXXXXXXX"); cp "$base/install.sh" "$ctl"; chmod 700 "$ctl"; mv "$ctl" "$control"
fi
# Atomic no-clobber publication; leave a vendor view supplied concurrently intact.
if [ "$current" = absent ]; then
    ln "$tmp" "$view" || fail 'View changed during installation'
else
    regular "$view" && [ "$(hash "$view")" = "$current" ] || fail 'View changed during installation'
    mv -f "$tmp" "$view"
fi
echo 'Hostname mappings view installed'
