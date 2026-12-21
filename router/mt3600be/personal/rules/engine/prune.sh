#!/bin/sh
# Purge unused managed RAM caches and verified filter sidecars. Keep both rollback slots.
set -eu
umask 077
parent=/tmp/routing-rules-cache
store=/usr/share/routing-rules
here=$(CDPATH='' cd -- "$(dirname "$0")" && pwd -P)
[ ! -L "$store" ] && [ ! -e "$store/.pending" ] && [ ! -L "$store/.pending" ] || exit 1
reap(){
    local claim="$1" home="${1%/*}" marker feed part file name path
    [ -f "$claim" ] && [ ! -L "$claim" ] && [ "$(wc -c <"$claim")" -le 32768 ] || return 1
    read -r marker feed part <"$claim" || return 1
    [ "$marker" = rr-sidecar-v1 ] && [ "$claim" = "$home/.pending-$feed" ] || return 1
    case "$feed" in feeds-*[!a-z0-9-]*|*..*) return 1;;feeds-*) ;;*) return 1;;esac
    case "$part" in .part.????????) ;;*) return 1;;esac
    case "${part#.part.}" in *[!a-zA-Z0-9]*) return 1;;esac
    awk 'NR>1 {
        if(NF!=2 || length($1)!=64 || $1!~/^[0-9a-f]+$/ || names[$2]++ ||
           ($2!="index.json" && $2!="feed.json" && $2!~/^[a-zA-Z0-9-]+[.]srs$/))exit 1
    } END {if(!names["index.json"] || !names["feed.json"] || NR<4)exit 1}' "$claim" || return 1
    for path in "$home/$part" "$home/$feed";do
        [ ! -L "$path" ] || return 1
        [ -e "$path" ] || continue
        [ -d "$path" ] || return 1
        # Leave unknown entries and changed files untouched, even inside a
        # temporary directory that belonged to us before power loss.
        for file in "$path"/* "$path"/.[!.]* "$path"/..?*;do
            [ -e "$file" ] || [ -L "$file" ] || continue
            name=${file##*/}
            [ -f "$file" ] && [ ! -L "$file" ] &&
                awk -v k="$name" -v h="$(sha256sum "$file" | cut -d' ' -f1)" \
                    'NR>1 && $2==k && $1==h {found=1} END {exit !found}' "$claim" || return 1
        done
        if [ "$path" = "$home/$part" ];then
            while read -r hash name;do
                [ "$hash" != rr-sidecar-v1 ] || continue
                rm -f "$path/$name" || return 1
            done <"$claim"
            rmdir "$path" || return 1
        else
            # Recheck both slots of current/previous and live ACLs using
            # the same full index/part validation as ordinary retirement.
            "$here/pack.sh" "${home##*/}-retire" "$claim" "$path" || return 1
        fi
    done
    rm -f "$claim"
}
if [ "${1:-}" = pending ];then
    status=0
    for profile in filters phishing;do
        [ -d "$store/$profile" ] && [ ! -L "$store/$profile" ] || continue
        for claim in "$store/$profile"/.pending-feeds-*;do
            [ -e "$claim" ] || [ -L "$claim" ] || continue
            reap "$claim" || status=1
        done
    done
    exit "$status"
fi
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
