# Sourced under the updater lock. Undo only the admitted changes, never keep a
# second copy of PassWall2 on flash. Both writes and recovery are restartable.
journal="$base/.pending"
ready=/tmp/mt3600be-routing/transaction-ready
rr_release_guard() {
    local attempt
    for attempt in 1 2 3;do
        if "$rrdir/gate.sh" off;then rr_guard=0;return 0;fi
        [ "$attempt" = 3 ] || sleep 1
    done
    echo transition_guard_unconfirmed >&2
    return 1
}
rr_marker() {
    [ ! -L "${ready%/*}" ] && [ ! -L "$ready" ] &&
        { [ -d "${ready%/*}" ] || mkdir "${ready%/*}"; } &&
        chmod 700 "${ready%/*}" && printf 'ready\n' >"$ready"
}
rr_sweep() {
    local d="$base/.pending.stage" f
    [ ! -L "$d" ] || return 1
    if [ ! -e "$d" ];then return 0;fi
    [ -d "$d" ] || return 1
    if [ ! -e "$d/owner" ];then rmdir "$d";return;fi
    regular_file "$d/owner" && [ "$(cat "$d/owner")" = rr-undo-v1 ] || return 1
    for f in header undo original-ui digest;do
        [ ! -L "$d/$f" ] && { [ ! -e "$d/$f" ] || regular_file "$d/$f"; } || return 1
    done
    rm -f "$d/header" "$d/undo" "$d/original-ui" "$d/digest" &&
        rm -f "$d/owner" && rmdir "$d"
}
rr_link() {
    if [ -L "$1" ];then readlink "$1"
    elif [ ! -e "$1" ];then echo -
    else return 1;fi
}
rr_selector() {
    local slot
    [ ! -L "$1/active-slot" ] || return 1
    if [ ! -e "$1/active-slot" ];then echo -;return;fi
    regular_file "$1/active-slot" && slot=$(cat "$1/active-slot") || return 1
    case "$slot" in a|b) echo "$slot";;*) return 1;;esac
}
rr_seal() {
    local file
    for file in header undo original-ui;do
        regular_file "$1/$file" || return 1
        sha "$1/$file" || return 1
    done
}
rr_begin() {
    local d="$base/.pending.stage" previous paused=0 goal="$work/old" from="$work/cfg" before after selector
    [ ! -e "$journal" ] && [ ! -L "$journal" ] || err 'Unfinished recovery'
    rr_sweep
    previous=$(rr_link "$base/previous")
    [ "$previous" = - ] || valid_pointer "$previous" || err 'Unexpected previous pointer'
    [ ! -L "$base/paused" ] || err 'Unexpected update marker'
    if [ -e "$base/paused" ];then regular_file "$base/paused";test ! -s "$base/paused";paused=1;fi
    # Offline repair of a missing or already broken current release cannot
    # revert to it. Finish installing the verified offline rescue instead.
    if [ "$recovery_only" = 1 ];then
        goal="$work/cfg";from="$work/old";paused=1
        selector=$(rr_selector "$base/$new_pointer")
    else
        selector=$(rr_selector "$base/current")
    fi
    before=$(semantic "$goal");after=$(semantic "$from")
    test "${#before}" = 64 && test "${#after}" = 64 || err 'Cannot establish transaction hashes'
    : >"$work/undo"
    if [ "$before" != "$after" ];then
        lua "$rrdir/undo.lua" diff "$goal" "$from" "$work/delta" >"$work/undo"
        mkdir "$work/proof";cp -p "$from/passwall2" "$work/proof/passwall2"
        lua "$rrdir/undo.lua" restore "$work/proof" "$work/delta" "$work/undo"
        [ "$(semantic "$work/proof")" = "$before" ] || err 'Cannot safely reverse UCI changes'
    fi
    test ! -L "${ready%/*}" && test ! -L "$ready" || err 'Unexpected transaction marker'
    rm -f "$ready"
    mkdir -m 700 "$d"
    echo rr-undo-v1 >"$d/owner"
    printf '%s %s %s %s %s %s %s %s %s %s %s %s\n' "${old_pointer:--}" "$new_pointer" "$previous" \
        "${rr_prev:--}" "${rr_slot:--}" "$selector" "$paused" "$first_install" "$missing_ui" "$recovery_only" "$before" "$after" >"$d/header"
    cp "$work/undo" "$d/undo"
    if [ "$first_install" = 1 ];then cp "$work/original-ui" "$d/original-ui";else : >"$d/original-ui";fi
    rr_seal "$d" >"$d/digest"
    # Flush staged releases as well as the journal before exposing a switch.
    sync
    mv "$d" "$journal"
    phase=1
    sync
}
rr_disarm() {
    # Keep the complete journal until the live pair has reached stable storage.
    sync && [ ! -e "$base/.pending.stage" ] && [ ! -L "$base/.pending.stage" ] &&
        mv "$journal" "$base/.pending.stage" || return 1
    phase=0
    sync && rm -f "$ready" && rr_sweep
}
rr_read() {
    local p
    [ -d "$journal" ] && [ ! -L "$journal" ] && regular_file "$journal/owner" &&
        [ "$(cat "$journal/owner")" = rr-undo-v1 ] && regular_file "$journal/digest" &&
        rr_seal "$journal" >"$work/checks" && cmp -s "$work/checks" "$journal/digest" || return 1
    read -r prior candidate previous oldslot nextslot selector pause first_install missing_ui recovery_only before after <"$journal/header" || return 1
    for p in "$prior" "$candidate" "$previous";do
        [ "$p" = - ] || pointer_name "$p" || return 1
    done
    pointer_name "$candidate" || return 1
    case "$oldslot:$nextslot:$selector" in [ab-]:[ab-]:[ab-]) ;; *) return 1;;esac
    case "$pause$first_install$missing_ui$recovery_only" in [01][01][01][01]) ;; *) return 1;;esac
    case "$before$after" in *[!a-f0-9]*) return 1;;esac
    [ "${#before}" = 64 ] && [ "${#after}" = 64 ] || return 1
    goal_link=$prior
    if [ "$recovery_only" = 1 ];then goal_link=$candidate;fi
    [ "$goal_link" = - ] || valid_pointer "$goal_link" || return 1
    [ "$previous" = - ] || valid_pointer "$previous" || return 1
    if [ "$goal_link" = - ];then [ "$first_install" = 1 ] || return 1;fi
    old_pointer=${goal_link#-}
}
rr_reconcile() {
    local live saved now current_ui original raw
    [ ! -L "${ready%/*}" ] && [ ! -L "$ready" ] && rm -f "$ready" || return 1
    rr_read && pending && regular_file "$pkg" || return 1
    raw=$(sha "$pkg") || return 1
    live=$(semantic "${pkg%/*}") || return 1
    if [ "$live" != "$before" ] && [ "$live" != "$after" ];then
        echo 'Unexpected concurrent edit. Live configuration retained.' >&2;return 1
    fi
    current_ui=$(rr_link "$ui") || {
        [ "$first_install" = 1 ] && regular_file "$ui" &&
            cmp -s "$ui" "$journal/original-ui" || return 1
        current_ui=original
    }
    [ "$current_ui" = "$ui_target" ] || [ "$current_ui" = original ] ||
        { [ "$current_ui" = - ] && [ "$missing_ui" = 1 ]; } || return 1
    now=$(rr_link "$base/current") || return 1
    [ "$now" = "$prior" ] || [ "$now" = "$candidate" ] || return 1
    saved=$(rr_link "$base/previous") || return 1
    [ "$saved" = "$previous" ] || [ "$saved" = "$prior" ] || return 1
    [ ! -L "$base/paused" ] && { [ ! -e "$base/paused" ] ||
        { regular_file "$base/paused" && [ ! -s "$base/paused" ]; }; } || return 1
    if [ "$live" != "$before" ];then
        mkdir "$work/restore" && cp -p "$pkg" "$work/restore/passwall2" || return 1
        if [ -s "$work/old/passwall2" ] && [ "$recovery_only" = 0 ];then
            cp -p "$work/old/passwall2" "$work/restore/passwall2" || return 1
        else
            lua "$rrdir/undo.lua" restore "$work/restore" "$work/delta" "$journal/undo" || return 1
        fi
        [ "$(semantic "$work/restore")" = "$before" ] || return 1
    fi
    pending && [ "$(sha "$pkg")" = "$raw" ] || return 1
    if [ "$recovery_only" = 0 ];then
        old_pointer=${prior#-};new_pointer=$candidate;newdir="$base/$candidate"
        rr_prev=${oldslot#-};rr_slot=${nextslot#-}
        if [ -n "$rr_slot" ];then rr_switched=1;fi
        if [ "$previous" = "$candidate" ];then
            # A resume can reuse the saved manual rollback target.
            ( old_pointer=$candidate;rr_unswitch ) || return 1
        else rr_unswitch || return 1;fi
    fi
    if [ "$now" != "$goal_link" ];then
        if [ "$goal_link" = - ];then rm -f "$base/current" || return 1
        else switch_link "$goal_link" "$base/current" || return 1;fi
    fi
    if [ "$saved" != "$previous" ];then
        if [ "$previous" = - ];then rm -f "$base/previous" || return 1
        else switch_link "$previous" "$base/previous" || return 1;fi
    fi
    if [ "$first_install" = 1 ] && [ "$current_ui" != original ];then
        original=$(mktemp "${ui%/*}/.rr-ui.XXXXXXXX") || return 1
        cp "$journal/original-ui" "$original" && chmod 644 "$original" &&
            lua "$helper" swap "$original" "$ui" || return 1
    elif [ "$missing_ui" = 1 ];then
        if [ "$recovery_only" = 1 ];then
            if [ "$current_ui" = - ];then ln -s "$ui_target" "$ui" || return 1;fi
        elif [ "$current_ui" = "$ui_target" ];then rm -f "$ui" || return 1;fi
    fi
    if [ "$pause" = 1 ];then : >"$base/paused" || return 1
    else rm -f "$base/paused" || return 1;fi
    if [ "$live" != "$before" ];then
        pending && [ "$(sha "$pkg")" = "$raw" ] && copy_atomic "$work/restore/passwall2" "$pkg" || return 1
    fi
    rr_consistent && sync && rr_marker
}
rr_consistent() {
    [ "$(rr_link "$base/current")" = "$goal_link" ] &&
        [ "$(rr_link "$base/previous")" = "$previous" ] &&
        [ "$(rr_selector "$base/current")" = "$selector" ] &&
        [ "$(semantic "${pkg%/*}")" = "$before" ] && pending || return 1
    if [ "$pause" = 1 ];then regular_file "$base/paused" && [ ! -s "$base/paused" ] || return 1
    else [ ! -e "$base/paused" ] && [ ! -L "$base/paused" ] || return 1;fi
    if [ "$first_install" = 1 ];then regular_file "$ui" && cmp -s "$ui" "$journal/original-ui"
    elif [ "$missing_ui" = 1 ] && [ "$recovery_only" = 0 ];then [ ! -L "$ui" ] && [ ! -e "$ui" ]
    else [ "$(rr_link "$ui")" = "$ui_target" ];fi
}
