#!/bin/sh
# Sourced only by the installer. A working older layout may be needed for
# startup or recovery until the new launcher and its managed files are ready.
layout_check(){
    local entry digest path rel from to old
    old="$bin/v2"
    test -d "$old" && test ! -L "$old" && regular "$root/files" &&
        test ! -L "$store" && test ! -L "$store/releases" || fail 'Unexpected adapter layout'
    "$old/state.sh" integrity || fail 'Previous installation needs repair'
    : >"$work/moves"
    : >"$work/moved"
    : >"$work/obsolete"
    while read -r digest path;do
        case "$path" in
            "$old"/*)
                rel=${path#"$old"/}
                case "$rel" in ''|.*|*[!a-z0-9._-]*) fail 'Unsafe previous filename';;esac
                match "$path" "$digest" || fail 'Previous adapter was edited'
                grep -Fq " $v/$rel" "$work/files" || fail 'Unknown previous component'
                printf '%s %s\n' "$digest" "$path" >>"$work/obsolete";;
        esac
    done <"$root/files"
    grep -Fq " $old/launch.sh" "$work/obsolete" || fail 'Launcher provenance missing'
    test ! -e "$data" && test ! -L "$data" || fail 'New service catalogue path already in use'
    for entry in "$store/current" "$store/previous";do
        if [ ! -e "$entry" ] && [ ! -L "$entry" ];then continue;fi
        test -L "$entry" && regular "$entry/release" &&
            test "$(readlink "$entry")" = "releases/$(sha "$entry/release")" ||
            fail 'Cannot verify existing release'
        path="$store/$(readlink "$entry")"
        test -d "$path" && test ! -L "$path" || fail 'Unsafe existing release'
        if [ -e "$path/v2-slot" ];then
            regular "$path/v2-slot" && grep -qx '[ab]' "$path/v2-slot" || fail 'Invalid slot'
            move_pair "$path/v2-slot" "$path/active-slot"
            for rel in a b;do
                from="$path/v2-$rel"
                if [ ! -e "$from" ] && [ "$rel" != "$(cat "$path/v2-slot")" ];then continue;fi
                test -d "$from" && test ! -L "$from" || fail 'Invalid slot directory'
                sh "$pkg/engine/pack.sh" list "$path/release" "$from" >/dev/null
                move_pair "$from" "$path/slot-$rel"
            done
        fi
        regular "$path/catalog-v1.json" || fail 'Missing previous service list'
        move_pair "$path/catalog-v1.json" "$path/services.json"
    done
    if [ -L "$store/current" ];then
        test "$(readlink "$prior_ui")" = "$store/current/catalog-v1.json" || fail 'Unexpected previous catalogue'
    else
        cmp -s "$prior_ui" "$pkg/luci/empty-catalog.json" || fail 'Unrecognized catalogue'
    fi
}
move_pair(){
    test ! -L "$2" && test ! -e "$2" || fail 'Migration target in use'
    printf '%s %s\n' "$1" "$2" >>"$work/moves"
}
layout_start(){
    local from to
    while read -r from to;do
        test ! -L "$from" && test ! -L "$to" && test ! -e "$to"
        printf '%s %s\n' "$from" "$to" >>"$work/moved"
        mv "$from" "$to"
    done <"$work/moves"
    if [ -L "$store/current" ];then ln -s "$store/current/services.json" "$data";fi
}
layout_undo(){
    local from to
    if [ -L "$data" ] && [ "$(readlink "$data")" = "$store/current/services.json" ];then
        rm -f "$data" || return 1
    fi
    while read -r from to;do
        if [ -e "$to" ] && [ ! -L "$to" ] && [ ! -e "$from" ] && [ ! -L "$from" ];then
            mv "$to" "$from" || return 1
        fi
        [ -e "$from" ] || return 1
    done <"$work/moved"
}
layout_done(){
    local digest path
    # All postconditions passed. Unknown files, changed files and user jobs stay.
    if [ "$(readlink "$prior_ui" || :)" = "$store/current/catalog-v1.json" ] ||
       { regular "$prior_ui" && cmp -s "$prior_ui" "$pkg/luci/empty-catalog.json"; };then rm -f "$prior_ui";fi
    while read -r digest path;do
        if match "$path" "$digest";then rm -f "$path";fi
    done <"$work/obsolete"
    rmdir "$bin/v2" 2>/dev/null || echo 'Review unknown files in the prior layout.' >&2
}
