#!/bin/sh
# Selected via PassWall2's global_app.sing_box_file. Keep the executable and
# generator owned by upstream. Preserve argv[0] for PW2 stop/monitor/pgrep.
set -eu
home=/usr/libexec/routing-rules/engine
real=/usr/bin/sing-box
cfg=/tmp/etc/passwall2/acl/acl_default.json
run_real() { exec -a "$0" "$real" "$@"; }
if [ "$#" != 3 ] || [ "$2" != -c ] || [ "$3" != "$cfg" ]; then run_real "$@"; fi
case "$1" in check|run) ;; *) run_real "$@";; esac
umask 077
test -s "$cfg" && test ! -L "$cfg" || exit 1
dir=/tmp/mt3600be-routing
test ! -L "$dir"
mkdir -p "$dir";chmod 700 "$dir"
pending=/usr/share/routing-rules/.pending
if [ -e "$pending" ] || [ -L "$pending" ]; then
    marker="$dir/transaction-ready"
    if [ ! -d "$pending" ] || [ -L "$pending" ] || [ ! -f "$marker" ] || [ -L "$marker" ] ||
        ! grep -qx 'ready' "$marker"; then
        echo 'MT3600BE: rule transaction recovery required before ACL startup' >&2
        exit 1
    fi
fi
if [ "$1" = run ]; then
    if [ -e "$dir/prepared" ]; then
        "$home/state.sh" integrity || { echo 'MT3600BE: incompatible PassWall2, core or adapter' >&2; exit 1; }
        sha256sum -c "$dir/prepared" >/dev/null
        "$home/dns-cache.sh" verify
        "$home/dns-cache.sh" release
    else
        result=$(lua "$home/bridge.lua" run "$cfg")
        test "$result" = native
    fi
    run_real "$@"
fi
stage=$(mktemp -d "$dir/check.XXXXXXXX")
trap 'rm -f "$stage/out" "$stage/base" "$stage/hash";rmdir "$stage"' EXIT
trap 'exit 1' INT TERM HUP
cp "$cfg" "$stage/base"
result=$(lua "$home/bridge.lua" render "$stage/base" "$stage/out")
case "$result" in
    native) rm -f "$dir/prepared"; "$real" "$@"; exit ;;
    verified) "$real" "$@"; exit ;;
    legacy|engine) ;;
    *) exit 1 ;;
esac
"$real" check -c "$stage/out"
cmp -s "$cfg" "$stage/base"
if [ "$result" = engine ]; then
    "$home/dns-cache.sh" prepare
    mv -f "$stage/base" "$dir/native.json"
else
    rm -f "$dir/prepared"
fi
mv -f "$stage/out" "$cfg"
if [ "$result" = engine ]; then
    sha256sum "$cfg" /etc/mt3600be-routing/options.json "$dir/native.json" >"$stage/hash"
    mv -f "$stage/hash" "$dir/prepared"
fi
