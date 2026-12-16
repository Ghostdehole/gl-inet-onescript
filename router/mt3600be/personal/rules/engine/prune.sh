#!/bin/sh
# Purge unused managed RAM caches and verified filter sidecars. Keep both rollback slots.
set -eu
umask 077
parent=/tmp/routing-rules-cache
store=/usr/share/routing-rules
here=$(CDPATH='' cd -- "$(dirname "$0")" && pwd -P)
[ -d "$parent" ] && [ ! -L "$parent" ] || exit 0
keep=" "
kept_feeds=" "
for root in "$store/current" "$store/previous"; do
    [ -f "$root/active-slot" ] || continue
    for slot in a b;do
        [ -d "$root/slot-$slot" ] || continue
        key=$("$here/pack.sh" list "$root/release" "$root/slot-$slot")
        keep="$keep$key "
        feed=$(lua "$here/filters.lua" filter-key "$root/slot-$slot/index.json")
        kept_feeds="$kept_feeds$feed "
    done
done
for profile in filters phishing;do
    [ -d "$store/$profile" ] && [ ! -L "$store/$profile" ] || continue
    for dir in "$store/$profile"/feeds-*;do
        [ -d "$dir" ] && [ ! -L "$dir" ] || continue
        case "$kept_feeds" in *" ${dir##*/} "*) continue;;esac
        "$here/pack.sh" "$profile-retire" "$store/current/release" "$dir" || echo 'Kept an unrecognized filter sidecar' >&2
    done
done
exec 7>"$parent/.prepare.lock"
flock -w 30 7
for dir in "$parent"/*;do
    [ -d "$dir/objects" ] && [ ! -L "$dir" ] && [ ! -L "$dir/objects" ] || continue
    key=${dir##*/}
    case "$key" in ''|*[!a-f0-9]*) continue;;esac
    [ "${#key}" -eq 64 ] || continue
    case "$keep" in *" $key "*) continue;;esac
    if grep -qF "$key" /tmp/etc/passwall2/acl/acl_*.json;then continue;fi
    [ -f "$dir/verified.sha" ] && [ ! -L "$dir/verified.sha" ] || continue
    awk 'NF!=2||$1!~/^[a-f0-9]+$/||length($1)!=64{exit 1}
        NR==1 && $2!="layout.json"{exit 1} NR>1 && $2!="objects/"$1{exit 1}
        END{if(NR<1000 || NR>5001)exit 1}' "$dir/verified.sha" || continue
    (cd "$dir" && sha256sum -c verified.sha >/dev/null) || continue
    while read -r hash path;do rm -f "$dir/$path";done <"$dir/verified.sha"
    rmdir "$dir/objects"
    rm -f "$dir/verified.sha"
    rmdir "$dir"
done
