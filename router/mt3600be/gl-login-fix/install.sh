#!/bin/sh
# Restore native one-click LuCI password submission in the known v3.0.7-r9 front end.
set -eu
umask 077
base=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd)
state=/usr/libexec/mt3600be-gl-login
core=/etc/glinjector/core.js
stock=097f4360a2e1cf06740d6ca0bbdef7161cf372fca0ceeace50b7a230a6d985a2
patched=ce621b7ba4aa22f58423a55a51fed410d524238efcb2077b770e9e4bc4fd5638
fail() { echo "$*" >&2; exit 1; }
unsupported() { echo "$*" >&2; exit 3; }
present() { [ -e "$1" ] || [ -L "$1" ]; }
regular() { [ -f "$1" ] && [ ! -L "$1" ]; }
action=${1:-status}
case "$action" in install|check|status|uninstall) ;; *) fail 'usage: install.sh install|check|status|uninstall';; esac
[ "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be ] && [ "$(cat /etc/version.build)" = 1204 ] ||
    unsupported 'Unrecognized board or firmware'
regular "$core" && apk info -e 'glinjector=3.0.7-r9' >/dev/null 2>&1 ||
    unsupported 'Supported GlInjector package is absent'
digest=$(sha256sum "$core")
case "${digest%% *}" in "$stock"|"$patched") ;; *) unsupported 'Unrecognized GlInjector template';; esac
files='install.sh patch.lua login.js'
for f in $files; do regular "$base/$f" || fail 'Incomplete login fix'; done
if present "$state"; then
    [ -d "$state" ] && [ ! -L "$state" ] || fail 'Unexpected login fix directory'
    for f in $files; do regular "$state/$f" && cmp -s "$state/$f" "$base/$f" || fail 'Changed standalone uninstaller'; done
fi
case "$action" in status|check) exec lua "$base/patch.lua" "$action" "$base";; esac
[ "$(id -u)" = 0 ] || fail 'Root required'
exec 8< /etc/glinjector
flock -n 8 || fail 'Another login fix is running'
tmp=''
if [ "$action" = install ] && [ ! -d "$state" ]; then
    tmp=$(mktemp -d /usr/libexec/.mt3600be-gl-login.XXXXXXXX)
    trap 'rm -f "$tmp/install.sh" "$tmp/patch.lua" "$tmp/login.js"; rmdir "$tmp" 2>/dev/null || :' EXIT
    for f in $files; do cp "$base/$f" "$tmp/$f"; done
    chmod 700 "$tmp/install.sh"
fi
lua "$base/patch.lua" "$action" "$base"
if [ -n "$tmp" ]; then mv "$tmp" "$state"; fi
if [ "$action" = uninstall ] && [ -d "$state" ]; then
    for f in $files; do rm -f "$state/$f"; done
    rmdir "$state"
fi
