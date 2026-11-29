#!/bin/sh
# Scoped, reversible adaptation of the vendor LuCI firewall status view.
set -eu
umask 077
here=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd)
view=/www/luci-static/resources/view/status/nftables.js
state=/usr/libexec/mt3600be-firewall-view
original=$state/nftables.js.orig
control=$state/install.sh
stock=ea6f5e1461e5b13a0958a309d8214923dc1a87a55b524714eac98779bdc3dff1
patched=0ed2c4a70118a5460f6a5db679a50a7f8100243bba426c437dc1b456f4b3b04f
fail() { echo "$*" >&2; exit 1; }
unsupported() { echo "$*" >&2; exit 3; }
regular() { [ -f "$1" ] && [ ! -L "$1" ]; }
present() { [ -e "$1" ] || [ -L "$1" ]; }
digest() { value=$(sha256sum "$1") || return 1; printf '%s\n' "${value%% *}"; }

action=${1:-status}
[ "$#" -le 1 ] || fail 'usage: install.sh install|status|uninstall'
case "$action" in
    install|status|check) ;;
    uninstall|remove) action=uninstall ;;
    *) fail 'usage: install.sh install|status|uninstall' ;;
esac
[ "$(cat /tmp/sysinfo/board_name 2>/dev/null)" = 'glinet,gl-mt3600be' ] &&
    [ "$(cat /etc/version.build 2>/dev/null)" = '1204' ] || unsupported 'Unsupported board or firmware build'
regular "$view" || unsupported 'LuCI firewall view is unavailable'
for alt in "$view.gz" "$view.br"; do present "$alt" && unsupported 'Unexpected precompressed firewall view'; done
if present "$state"; then [ -d "$state" ] && [ ! -L "$state" ] || fail 'Unexpected state directory'; fi
if [ "$action" = install ] || [ "$action" = uninstall ]; then
    [ "$(id -u)" = 0 ] || fail 'Root required'
    exec 8< "${view%/*}"
    flock -n 8 || fail 'Another firewall view installer is running'
fi
current=$(digest "$view")
case "$current" in "$stock"|"$patched") ;; *) unsupported 'Unrecognized firewall view checksum';; esac
if present "$original"; then regular "$original" && [ "$(digest "$original")" = "$stock" ] || fail 'Invalid firewall view backup'; fi
if present "$control"; then regular "$control" && cmp -s "$here/install.sh" "$control" || fail 'Unexpected standalone uninstaller'; fi
case "$action:$current" in
    status:"$stock") echo 'Original LuCI firewall view'; exit 0 ;;
    check:"$stock") echo 'Original LuCI firewall view'; exit 1 ;;
    status:"$patched"|check:"$patched"|install:"$patched")
        regular "$original" && regular "$control" || fail 'Missing firewall backup or uninstaller'
        echo 'Installed: GL firewall compatibility rule identified'; exit 0 ;;
esac
tmp=''
saved=''
cleanup() {
    [ -z "$tmp" ] || rm -f "$tmp"
    [ -z "$saved" ] || rm -f "$saved"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if [ "$action" = install ]; then
    regular "$here/patch.awk" && regular "$here/compat.js" || fail 'Missing firewall patch files'
    tmp=$(mktemp "${view%/*}/.mt3600be-firewall-view.XXXXXXXX")
    cp -p "$view" "$tmp"
    awk -v helper="$here/compat.js" -f "$here/patch.awk" "$view" > "$tmp" || fail 'Firewall patch anchors do not match'
    [ "$(digest "$tmp")" = "$patched" ] || fail 'Patched firewall view checksum mismatch'
    if [ ! -d "$state" ]; then mkdir -m 700 "$state"; fi
    if [ ! -f "$original" ]; then
        saved=$(mktemp "$state/.original.XXXXXXXX")
        cp -p "$view" "$saved"
        [ "$(digest "$saved")" = "$stock" ] || fail 'View changed during backup'
        mv -f "$saved" "$original"
        saved=''
    fi
    if [ ! -f "$control" ]; then
        saved=$(mktemp "$state/.control.XXXXXXXX")
        cp "$here/install.sh" "$saved"
        chmod 700 "$saved"
        mv -f "$saved" "$control"
        saved=''
    fi
    [ "$(digest "$view")" = "$stock" ] || fail 'View changed during installation'
    mv -f "$tmp" "$view"
    tmp=''
    echo 'Firewall view installed. Hard-refresh the browser page.'
else
    if [ "$current" = "$patched" ]; then
        regular "$original" || fail 'Missing original firewall view backup'
        tmp=$(mktemp "${view%/*}/.mt3600be-firewall-view.XXXXXXXX")
        cp -p "$original" "$tmp"
        [ "$(digest "$tmp")" = "$stock" ] && [ "$(digest "$view")" = "$patched" ] || fail 'View or backup changed'
        mv -f "$tmp" "$view"
        tmp=''
    fi
    if [ -d "$state" ]; then rm -f "$original" "$control"; rmdir "$state" || fail 'Unrecognized state retained'; fi
    echo 'Original firewall view restored. Hard-refresh the browser page.'
fi
