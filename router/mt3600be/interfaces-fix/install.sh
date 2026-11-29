#!/bin/sh
# Install or independently remove the MT3600BE LuCI cellular IPv6 view patch.
set -eu
umask 077

here=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd)
view=/www/luci-static/resources/view/network/interfaces.js
state=/usr/libexec/mt3600be-interfaces
original=$state/interfaces.js.orig
control=$state/install.sh
stock=4d38273353d729a00511c12bff99906aad5b8c14562478ccd68c6dfc0b1a5761
patched=2e5e5fc72d5209cc3ecb3113ef49b41bf3f612704e178d3b4a2178a44471d236

fail() { echo "$*" >&2; exit 1; }
unsupported() { echo "$*" >&2; exit 3; }
digest() {
    value=$(sha256sum "$1") || return 1
    printf '%s\n' "${value%% *}"
}
regular() { [ -f "$1" ] && [ ! -L "$1" ]; }
present() { [ -e "$1" ] || [ -L "$1" ]; }

action=${1:-status}
[ "$#" -le 1 ] || fail 'usage: install.sh install|status|uninstall'
case "$action" in
    status|check|install) ;;
    uninstall|remove) action=uninstall ;;
    *) fail 'usage: install.sh install|status|uninstall' ;;
esac
[ "$(cat /tmp/sysinfo/board_name 2>/dev/null)" = 'glinet,gl-mt3600be' ] &&
    [ "$(cat /etc/version.build 2>/dev/null)" = 1204 ] ||
    unsupported 'Unsupported board or firmware build; requires GL-MT3600BE build 1204'
regular "$view" || unsupported 'Original GL LuCI interface page is unavailable'
for sibling in "$view.gz" "$view.br"; do
    if present "$sibling"; then unsupported 'Unexpected precompressed interface page'; fi
done
if present "$state"; then
    [ -d "$state" ] && [ ! -L "$state" ] || fail 'Unexpected installer state directory'
fi
if [ "$action" != status ] && [ "$action" != check ]; then
    [ "$(id -u)" = 0 ] || fail 'Root required'
    # Lock an existing directory without creating an on-flash lock file.
    exec 8< "${view%/*}"
    flock -n 8 || fail 'Interface page installer is busy'
fi
current=$(digest "$view")
case "$current" in
    "$stock"|"$patched") ;;
    *) unsupported 'Unrecognized interface page hash; preserved existing file' ;;
esac
if present "$original"; then
    regular "$original" && [ "$(digest "$original")" = "$stock" ] || fail 'Invalid original view backup'
fi
if present "$control"; then
    regular "$control" && cmp -s "$here/install.sh" "$control" || fail 'Unexpected standalone uninstaller'
fi

case "$action:$current" in
    status:"$patched"|check:"$patched")
        regular "$original" && regular "$control" || fail 'Patched page present; uninstaller or backup missing'
        echo 'Installed: GL cellular IPv6 is managed outside the writable interface list'
        exit 0 ;;
    status:*|check:*) echo 'Original LuCI interface page'; exit 1 ;;
esac

temp_view=''
temp_state=''
cleanup() {
    [ -z "$temp_view" ] || rm -f "$temp_view"
    [ -z "$temp_state" ] || rm -f "$temp_state"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if [ "$action" = install ]; then
    if [ "$current" = "$stock" ]; then
        regular "$here/compat.js" && regular "$here/patch.awk" || fail 'Missing patch assets'
        temp_view=$(mktemp "${view%/*}/.mt3600be-interfaces.XXXXXXXX")
        cp -p "$view" "$temp_view"
        awk -v helper="$here/compat.js" -f "$here/patch.awk" "$view" > "$temp_view" ||
            fail 'LuCI patch anchors do not match'
        [ "$(digest "$temp_view")" = "$patched" ] || fail 'Patched page checksum mismatch'
    elif [ ! -f "$original" ]; then
        fail 'Missing original view backup'
    fi
    if [ ! -d "$state" ]; then mkdir -m 700 "$state"; fi
    if [ ! -f "$original" ]; then
        temp_state=$(mktemp "$state/.original.XXXXXXXX")
        cp -p "$view" "$temp_state"
        [ "$(digest "$temp_state")" = "$stock" ] || fail 'Live page changed during backup'
        mv -f "$temp_state" "$original"
        temp_state=''
    fi
    if [ ! -f "$control" ]; then
        temp_state=$(mktemp "$state/.control.XXXXXXXX")
        cp "$here/install.sh" "$temp_state"
        chmod 700 "$temp_state"
        mv -f "$temp_state" "$control"
        temp_state=''
    fi
    if [ -n "$temp_view" ]; then
        [ "$(digest "$view")" = "$stock" ] || fail 'Live page changed during installation'
        mv -f "$temp_view" "$view"
        temp_view=''
    fi
    echo 'Installed. Hard-refresh the Interfaces page to load the new JavaScript.'
else
    if [ "$current" = "$patched" ]; then
        regular "$original" || fail 'Missing original view backup'
        temp_view=$(mktemp "${view%/*}/.mt3600be-interfaces.XXXXXXXX")
        cp -p "$original" "$temp_view"
        [ "$(digest "$temp_view")" = "$stock" ] && [ "$(digest "$view")" = "$patched" ] ||
            fail 'Live page or backup changed during removal'
        mv -f "$temp_view" "$view"
        temp_view=''
    fi
    if [ -d "$state" ]; then
        rm -f "$original" "$control"
        rmdir "$state" || fail 'Original page restored; unrecognized installer state retained'
    fi
    echo 'Original interface page restored. Hard-refresh to load it.'
fi
