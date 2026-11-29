#!/bin/sh
# Scoped, reversible adaptation of the vendor LuCI channel-analysis view.
set -eu
umask 077
here=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd)
view=/www/luci-static/resources/view/status/channel_analysis.js
state=/usr/libexec/mt3600be-channel
original=$state/channel_analysis.js.orig
control=$state/install.sh
stock=c575c928f580cc10173408e5cb9d5d1e54506a75221dd470ee1fa5afca0b1943
patched=d5db7f7c332f1901d87fa313cf790cc20357953687766ae796cad4e2bce09947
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
regular "$view" || unsupported 'LuCI channel view is unavailable'
for alt in "$view.gz" "$view.br"; do present "$alt" && unsupported 'Unexpected precompressed channel view'; done
if present "$state"; then [ -d "$state" ] && [ ! -L "$state" ] || fail 'Unexpected state directory'; fi
if [ "$action" = install ] || [ "$action" = uninstall ]; then
    [ "$(id -u)" = 0 ] || fail 'Root required'
    exec 8< "${view%/*}"
    flock -n 8 || fail 'Another channel view installer is running'
fi
current=$(digest "$view")
case "$current" in "$stock"|"$patched") ;; *) unsupported 'Unrecognized channel view checksum';; esac
if present "$original"; then regular "$original" && [ "$(digest "$original")" = "$stock" ] || fail 'Invalid channel view backup'; fi
if present "$control"; then regular "$control" && cmp -s "$here/install.sh" "$control" || fail 'Unexpected standalone uninstaller'; fi
case "$action:$current" in
    status:"$stock") echo 'Original LuCI channel view'; exit 0 ;;
    check:"$stock") echo 'Original LuCI channel view'; exit 1 ;;
    status:"$patched"|check:"$patched"|install:"$patched")
        regular "$original" && regular "$control" || fail 'Missing channel backup or uninstaller'
        echo 'Installed: GL radio channels, manual neighborhood scan'; exit 0 ;;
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
    regular "$here/patch.awk" && regular "$here/compat.js" || fail 'Missing channel patch files'
    tmp=$(mktemp "${view%/*}/.mt3600be-channel.XXXXXXXX")
    cp -p "$view" "$tmp"
    awk -f "$here/patch.awk" "$view" > "$tmp" || fail 'Channel patch anchors do not match'
    cat "$here/compat.js" >> "$tmp"
    [ "$(digest "$tmp")" = "$patched" ] || fail 'Patched channel view checksum mismatch'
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
    echo 'Channel view installed. Hard-refresh the browser page.'
else
    if [ "$current" = "$patched" ]; then
        regular "$original" || fail 'Missing original channel view backup'
        tmp=$(mktemp "${view%/*}/.mt3600be-channel.XXXXXXXX")
        cp -p "$original" "$tmp"
        [ "$(digest "$tmp")" = "$stock" ] && [ "$(digest "$view")" = "$patched" ] || fail 'View or backup changed'
        mv -f "$tmp" "$view"
        tmp=''
    fi
    if [ -d "$state" ]; then rm -f "$original" "$control"; rmdir "$state" || fail 'Unrecognized state retained'; fi
    echo 'Original channel view restored. Hard-refresh the browser page.'
fi
