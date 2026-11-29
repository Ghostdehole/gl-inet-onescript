#!/bin/sh
# Install, check or remove a service-scoped QuickStart APK feed probe.
set -eu
umask 077
here=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd)
init=/etc/init.d/quickstart
private=/usr/libexec/mt3600be-quickstart
adapter=$private/curl
marker='procd_append_param env "PATH=/usr/libexec/mt3600be-quickstart:$PATH"'
owned='# mt3600be-quickstart-feed-v1 (private to the QuickStart procd instance)'
fail() { echo "$*" >&2; exit 1; }
has_hook() { grep -Fqx "$(printf '\t')$marker" "$init"; }
probe_installed() {
    [ -x "$adapter" ] && [ ! -L "$adapter" ] && cmp -s "$here/curl" "$adapter" && has_hook
}

action=${1:-check}
case "$action" in
    check) probe_installed && { echo 'QuickStart signed-index probe installed'; exit 0; }; exit 1 ;;
    install|remove) ;;
    *) fail 'usage: install.sh [install|check|remove]' ;;
esac
[ "$(id -u)" = 0 ] || fail 'QuickStart feed adapter requires root'
[ -f "$init" ] && [ -x "$init" ] && [ ! -L "$init" ] || fail 'QuickStart init script unavailable'
[ ! -L "$private" ] && [ ! -L "$adapter" ] || fail 'Unexpected symlink at private curl path'
if [ -e "$adapter" ]; then
    [ -f "$adapter" ] && grep -Fxq "$owned" "$adapter" || fail 'Unmanaged file at private curl path'
fi

exec 8< /etc/init.d
flock -n 8 || fail 'Another QuickStart feed installer is running'
case "$action" in
    install)
        if probe_installed; then echo 'QuickStart signed-index probe already installed'; exit 0; fi
        [ -f "$here/curl" ] && grep -Fxq "$owned" "$here/curl" || fail 'Missing probe payload'
        [ -x /usr/bin/curl ] && command -v apk >/dev/null || fail 'Missing curl or apk'
        ;;
    remove)
        if ! has_hook && [ ! -e "$adapter" ]; then exit 0; fi
        ;;
esac

stage=$(mktemp -d /etc/init.d/.mt3600be-quickstart.XXXXXXXX)
had_process=0
"$init" running >/dev/null 2>&1 && had_process=1
changed_init=0
changed_adapter=0
created_private=0
pending=''
restart_service() {
    "$init" restart >/dev/null || return 1
    for tick in 1 2 3 4 5 6 7 8; do
        if [ -S /var/run/quickstart/local.sock ] && "$init" running >/dev/null 2>&1; then return 0; fi
        sleep 1
    done
    return 1
}
finish() {
    rc=$?
    trap - EXIT HUP INT TERM
    set +e
    if [ "$rc" -ne 0 ]; then
        if [ "$changed_adapter" = 1 ]; then
            if [ -f "$stage/old-curl" ]; then cp -p "$stage/old-curl" "$adapter"; else rm -f "$adapter"; fi
        fi
        if [ "$changed_init" = 1 ]; then mv -f "$stage/original" "$init"; fi
        if [ "$had_process" = 1 ] && [ "$changed_init$changed_adapter" != 00 ]; then restart_service; fi
    fi
    if [ -n "$pending" ]; then rm -f "$pending"; fi
    if [ "$created_private" = 1 ] && [ "$rc" -ne 0 ]; then rmdir "$private"; fi
    rm -f "$stage/old-curl" "$stage/original" "$stage/new"
    rmdir "$stage"
    exit "$rc"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM
cp -p "$init" "$stage/original"
cp -p "$init" "$stage/new"
if [ -f "$adapter" ]; then cp -p "$adapter" "$stage/old-curl"; fi

if [ "$action" = install ]; then
    if ! has_hook; then
        awk -v hook="$marker" '
          /^[[:space:]]*procd_set_param command \/usr\/sbin\/quickstart serve --unix \/var\/run\/quickstart\/local\.sock[[:space:]]*$/ {commands++}
          /^[[:space:]]*procd_close_instance[[:space:]]*$/ {
              if (commands == 1) {print "\t"hook; inserted++}
              closes++
          }
          {print}
          END {if (commands != 1 || closes != 1 || inserted != 1) exit 1}
        ' "$stage/original" > "$stage/new" || fail 'Unknown QuickStart procd layout; no changes made'
    fi
    if [ ! -d "$private" ]; then mkdir -m 755 "$private"; created_private=1; fi
    pending=$(mktemp "$private/.curl.XXXXXXXX")
    cp "$here/curl" "$pending"
    chmod 755 "$pending"
    mv -f "$pending" "$adapter"
    changed_adapter=1
else
    # Only remove our own procd line, preserving other local edits.
    awk -v line="$(printf '\t')$marker" '$0 != line' "$stage/original" > "$stage/new"
fi
if ! cmp -s "$stage/new" "$init"; then
    cmp -s "$init" "$stage/original" || fail 'QuickStart init changed concurrently'
    mv -f "$stage/new" "$init"
    changed_init=1
fi
if [ "$action" = remove ] && [ -f "$adapter" ]; then
    rm "$adapter"
    changed_adapter=1
fi
if [ "$had_process" = 1 ]; then restart_service || fail 'QuickStart did not return; restoring previous files'; fi
if [ "$action" = remove ] && [ -d "$private" ]; then rmdir "$private" 2>/dev/null || :; fi
echo "QuickStart signed-index probe: $action complete"
