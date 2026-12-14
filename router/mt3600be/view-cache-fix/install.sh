#!/bin/sh
# Scoped, reversible adaptation of the server-rendered LuCI module cache key.
set -eu
umask 077
here=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd)
view=/usr/share/ucode/luci/template/view.ut
state=/usr/libexec/mt3600be-view-cache
original=$state/view.ut.orig
control=$state/install.sh
stock=785bf7d4cceb5cdd9f113cbede0bde5b69e35b69cc1b51d2e498665d50091d62
previous=e86c76115e96a83e12f59365c928fe571bc818376d87fadfe8c338c651a61f32
previous_control=fe9727c1ae5d460c21b32a3a6e52b1de6a08dec9c42be0cbbeb10dffc37f3486
before_services=9450f793a16a31687f973d5966537729a47da8aadba78fe2cc95a1c305c02e60
before_services_control=f364a96b138cbdcd70e3e0f40d4df6bc14d18d63ef0bc9319b44d4c877ae7eee
patched=0eb0c4c5c3392f442a0b8e14c298472ec4bc9b7c1b94b60859611ff793466211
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
regular "$view" || unsupported 'LuCI view template is unavailable'
if present "$state"; then [ -d "$state" ] && [ ! -L "$state" ] || fail 'Unexpected state directory'; fi
if [ "$action" = install ] || [ "$action" = uninstall ]; then
    [ "$(id -u)" = 0 ] || fail 'Root required'
    exec 8< "${view%/*}"
    flock -n 8 || fail 'Another view template installer is running'
fi
current=$(digest "$view")
case "$current" in "$stock"|"$previous"|"$before_services"|"$patched") ;; *) unsupported 'Unrecognized view template checksum';; esac
if present "$original"; then regular "$original" && [ "$(digest "$original")" = "$stock" ] || fail 'Invalid view template backup'; fi
if present "$control"; then
    regular "$control" || fail 'Unexpected standalone uninstaller'
    if ! cmp -s "$here/install.sh" "$control"; then
        case "$(digest "$control")" in
            "$previous_control"|"$before_services_control") ;;
            *) fail 'Unexpected standalone uninstaller' ;;
        esac
    fi
fi
if [ "$current" != "$stock" ]; then regular "$original" && regular "$control" || fail 'Missing template backup or uninstaller'; fi
case "$action:$current" in
    status:"$stock") echo 'Original LuCI view template'; exit 0 ;;
    check:"$stock") echo 'Original LuCI view template'; exit 1 ;;
    status:"$previous"|status:"$before_services") echo 'Earlier LuCI view cache patch; run view-cache-fix'; exit 0 ;;
    check:"$previous"|check:"$before_services") exit 1 ;;
    status:"$patched"|check:"$patched"|install:"$patched")
        regular "$original" && regular "$control" || fail 'Missing template backup or uninstaller'
        echo 'Installed: per-view module cache keys'; exit 0 ;;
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
    regular "$here/view.ut" || fail 'Missing template patch'
    tmp=$(mktemp "${view%/*}/.mt3600be-view-cache.XXXXXXXX")
    cp -p "$view" "$tmp"
    cat "$here/view.ut" > "$tmp"
    [ "$(digest "$tmp")" = "$patched" ] || fail 'Patched view template checksum mismatch'
    ucode -e 'if (type(loadfile(ARGV[0], { raw_mode: false })) != "function") die("Invalid template");' "$tmp" ||
        fail 'Template compilation failed'
    if [ ! -d "$state" ]; then mkdir -m 700 "$state"; fi
    if [ ! -f "$original" ]; then
        saved=$(mktemp "$state/.original.XXXXXXXX")
        cp -p "$view" "$saved"
        [ "$(digest "$saved")" = "$stock" ] || fail 'View changed during backup'
        mv -f "$saved" "$original"
        saved=''
    fi
    if ! cmp -s "$here/install.sh" "$control"; then
        saved=$(mktemp "$state/.control.XXXXXXXX")
        cp "$here/install.sh" "$saved"
        chmod 700 "$saved"
        mv -f "$saved" "$control"
        saved=''
    fi
    [ "$(digest "$view")" = "$current" ] || fail 'View changed during installation'
    mv -f "$tmp" "$view"
    tmp=''
    echo 'View cache keys installed. Reopen the LuCI page.'
else
    if [ "$current" != "$stock" ]; then
        regular "$original" || fail 'Missing original view template backup'
        tmp=$(mktemp "${view%/*}/.mt3600be-view-cache.XXXXXXXX")
        cp -p "$original" "$tmp"
        [ "$(digest "$tmp")" = "$stock" ] && [ "$(digest "$view")" = "$current" ] || fail 'View or backup changed'
        mv -f "$tmp" "$view"
        tmp=''
    fi
    if [ -d "$state" ]; then rm -f "$original" "$control"; rmdir "$state" || fail 'Unrecognized state retained'; fi
    echo 'Original LuCI view template restored.'
fi
