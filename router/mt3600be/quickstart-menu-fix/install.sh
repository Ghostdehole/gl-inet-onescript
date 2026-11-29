#!/bin/sh
# Rebuild LuCI's menu from installed features, independently of daemon startup.
set -eu
umask 077
here=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd)
controller=/usr/lib/lua/luci/controller/quickstart.lua
footer=/usr/share/ucode/luci/template/themes/argon/footer.ut
scripts=/usr/share/ucode/luci/template/themes/argon/page_scripts.ut
renderer=/www/luci-static/resources/menu-argon.js
sidebar=/www/luci-static/resources/mt3600be-quickstart-menu-v1.js
state=/usr/libexec/mt3600be-quickstart-menu
control=$state/install.sh
original_lua=52bdbd3282d73905ef6ad3d663b9dd66893ebef0586aca649d3e78d277c81075
patched_lua=f5a4bae728c823b77e1802d9e0fa53cedbb68b75ffebde15a718c0b54670b513
footer_hash=a5a259ec00b3fdc45bf7352ee41d4bb42ffa548273eace30e644659a5af005aa
renderer_hash=88613c3fc8d2a3636fa032d5b80e43b54680f4670f976e1e24c13e9330f4a21e
original_scripts=fcf87b6910d64c6d26c09aae35377e4025d77c120756cb8ad0b537eb1010d93f
patched_scripts=799efa9170dc1c308bf6c071463bec863958381733235e71990795735f0325ff
sidebar_hash=3bf641544875f6575503040abf619ecd918ba1828d12ad46364f3e6c89faed7d

fail() { echo "$*" >&2; exit 1; }
unsupported() { echo "$*" >&2; exit 3; }
present() { [ -e "$1" ] || [ -L "$1" ]; }
digest() { value=$(sha256sum "$1") || return 1; printf '%s\n' "${value%% *}"; }
identity() {
    if ! present "$1"; then echo missing; return; fi
    [ -f "$1" ] && [ ! -L "$1" ] || fail "Unexpected file type: $1"
    digest "$1"
}

action=${1:-status}
[ "$#" -le 1 ] || fail 'Usage: install.sh install|status|check|uninstall'
case "$action" in install|status|check|uninstall) ;; remove) action=uninstall ;; *) fail 'Unknown action';; esac
[ "$(cat /tmp/sysinfo/board_name)" = 'glinet,gl-mt3600be' ] &&
    [ "$(cat /etc/version.build)" = 1204 ] || unsupported 'Unsupported router or GL firmware build'
if present "$state"; then [ -d "$state" ] && [ ! -L "$state" ] || fail 'Unexpected uninstaller directory'; fi
case "$action" in install|uninstall)
    [ "$(id -u)" = 0 ] || fail 'Root required'
    exec 8< /usr/libexec
    flock -n 8 || fail 'Another menu installer is running'
esac
lua_id=$(identity "$controller")
footer_id=$(identity "$footer")
scripts_id=$(identity "$scripts")
sidebar_id=$(identity "$sidebar")
control_id=$(identity "$control")
self_id=$(digest "$here/install.sh")
case "$lua_id" in "$original_lua"|"$patched_lua") ;; missing) [ "$action" = uninstall ] || unsupported 'QuickStart controller not installed';; *) unsupported 'Unrecognized QuickStart controller checksum';; esac
# The signed theme's footer includes page_scripts.ut. Its !is_login branch
# contains the loader. Verify both paths before touching the shared template.
case "$footer_id:$scripts_id" in
    missing:missing) ;;
    "$footer_hash:$original_scripts"|"$footer_hash:$patched_scripts")
        [ "$(identity "$renderer")" = "$renderer_hash" ] || unsupported 'Unrecognized Argon menu renderer' ;;
    *) unsupported 'Unrecognized Argon footer or page scripts checksum' ;;
esac
case "$sidebar_id" in missing|"$sidebar_hash") ;; *) fail 'Unmanaged file at sidebar module path';; esac
case "$control_id" in missing|"$self_id") ;; *) fail 'Unrecognized standalone uninstaller';; esac

installed() {
    [ "$lua_id" = "$patched_lua" ] && [ "$control_id" = "$self_id" ] &&
        { [ "$scripts_id" = missing ] || { [ "$scripts_id" = "$patched_scripts" ] && [ "$sidebar_id" = "$sidebar_hash" ]; }; }
}
case "$action" in
    status|check)
        if installed; then echo 'QuickStart boot-safe menu installed'; exit 0; fi
        echo 'QuickStart menu patch is not fully installed'
        [ "$action" = status ]; exit ;;
    install)
        if installed; then echo 'QuickStart boot-safe menu already installed'; exit 0; fi
        if [ "$scripts_id" != missing ]; then
            [ "$(identity "$here/sidebar.js")" = "$sidebar_hash" ] || fail 'Missing or incorrect sidebar module'
        fi ;;
esac

# Prepare and verify both source edits before replacing anything. Keep preimages
# in RAM for rollback. The standalone uninstaller reverses the exact same lines.
stage=$(mktemp -d /tmp/mt3600be-quickstart-menu.XXXXXXXX)
pending=''
changed=''
made_state=0
file_for() {
    case "$1" in lua) echo "$controller";; scripts) echo "$scripts";; sidebar) echo "$sidebar";; control) echo "$control";; esac
}
atomic_copy() {
    pending=$(mktemp "${2%/*}/.qs-menu.XXXXXXXX") || return 1
    cp -p "$1" "$pending" && mv -f "$pending" "$2" || return 1
    pending=''
}
finish() {
    rc=$?
    trap - EXIT HUP INT TERM
    set +e
    [ -z "$pending" ] || rm -f "$pending"
    if [ "$rc" != 0 ]; then
        for key in $changed; do
            path=$(file_for "$key")
            if [ -f "$stage/$key.old" ]; then atomic_copy "$stage/$key.old" "$path"; else rm -f "$path"; fi
        done
        if [ "$made_state" = 1 ]; then rmdir "$state"; fi
    fi
    rm -f "$stage"/*.old "$stage"/*.new
    rmdir "$stage"
    exit "$rc"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM
for key in lua scripts sidebar control; do
    path=$(file_for "$key")
    if [ -f "$path" ]; then cp -p "$path" "$stage/$key.old"; fi
done
prepare_edit() {
    key=$1
    old=$2; new=$3; expected=$4
    cp -p "$stage/$key.old" "$stage/$key.new"
    awk -v old="$old" -v new="$new" '
        $0 == old { print new; found++; next } { print }
        END { if (found != 1) exit 1 }
    ' "$stage/$key.old" > "$stage/$key.new" || fail "Unrecognized $key source line"
    [ "$(digest "$stage/$key.new")" = "$expected" ] || fail "Unexpected $key patch output"
}
commit_file() {
    key=$1
    path=$(file_for "$key")
    [ "$(identity "$path")" = "$2" ] || fail "File changed during install: $path"
    if [ -f "$stage/$key.new" ]; then
        atomic_copy "$stage/$key.new" "$path" || fail "Cannot replace $path"
    else
        rm -f "$path"
    fi
    changed="$key $changed"
}

old_guard='    if luci.sys.call("pgrep quickstart >/dev/null") == 0 then'
new_guard='    if nixio.fs.access("/usr/sbin/quickstart") then'
old_loader="<script type=\"text/javascript\">L.require('menu-argon')</script>"
new_loader="<script type=\"text/javascript\">L.require('mt3600be-quickstart-menu-v1').then(function(menu) { return menu.render(); }).catch(function(error) { console.error(error); return L.require('menu-argon'); })</script>"
if [ "$action" = install ]; then
    if [ "$lua_id" = "$original_lua" ]; then prepare_edit lua "$old_guard" "$new_guard" "$patched_lua"; fi
    if [ "$scripts_id" = "$original_scripts" ]; then prepare_edit scripts "$old_loader" "$new_loader" "$patched_scripts"; fi
    if [ "$control_id" = missing ]; then
        cp "$here/install.sh" "$stage/control.new"; chmod 700 "$stage/control.new"
    fi
    if [ "$scripts_id" != missing ] && [ "$sidebar_id" = missing ]; then
        cp "$here/sidebar.js" "$stage/sidebar.new"; chmod 644 "$stage/sidebar.new"
    fi
    if [ ! -d "$state" ]; then mkdir -m 700 "$state"; made_state=1; fi
    if [ -f "$stage/control.new" ]; then commit_file control "$control_id"; fi
    if [ -f "$stage/sidebar.new" ]; then commit_file sidebar "$sidebar_id"; fi
    if [ -f "$stage/lua.new" ]; then commit_file lua "$lua_id"; fi
    if [ -f "$stage/scripts.new" ]; then commit_file scripts "$scripts_id"; fi
    echo 'Installed QuickStart boot-safe menu. Reopen the LuCI page.'
else
    if [ "$lua_id" = "$patched_lua" ]; then prepare_edit lua "$new_guard" "$old_guard" "$original_lua"; fi
    if [ "$scripts_id" = "$patched_scripts" ]; then prepare_edit scripts "$new_loader" "$old_loader" "$original_scripts"; fi
    if [ -f "$stage/scripts.new" ]; then commit_file scripts "$scripts_id"; fi
    if [ -f "$stage/lua.new" ]; then commit_file lua "$lua_id"; fi
    if [ "$sidebar_id" != missing ]; then commit_file sidebar "$sidebar_id"; fi
    if [ "$control_id" != missing ]; then commit_file control "$control_id"; fi
    if [ -d "$state" ]; then rmdir "$state" || fail 'Unrecognized state retained'; fi
    echo 'Restored original QuickStart menu and Argon navigation.'
fi
