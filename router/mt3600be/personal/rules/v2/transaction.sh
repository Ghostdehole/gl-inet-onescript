# Sourced exclusively by the version-locked canonical updater under its existing flock.
rrdir="$scriptdir/v2"
rr_dirty=0
rr_prev=
rr_switched=0
rr_slot=
rr_guard=0
rr_source=
rr_cache=
rr_preflight() {
    local oldpack= oldhash= oldfeed= newfeed= fresh= newhash= profile flag enabled filter_mode
    want_filters=0
    if [ -e "$newdir/v2-slot" ];then
        regular_file "$newdir/v2-slot" || err 'Unexpected V2 slot'
        rr_prev=$(cat "$newdir/v2-slot")
        case "$rr_prev" in a|b) ;; *) err 'Invalid original V2 slot';; esac
        oldpack="$newdir/v2-$rr_prev"
        oldhash=$("$rrdir/pack.sh" list "$work/release" "$oldpack") || err 'Current V2 pair failed verification'
    fi
    if [ "$offline" = 1 ];then
        if [ -z "$oldpack" ];then
            grep -Fxq "$tag" /etc/mt3600be-routing/legacy-releases || err 'No validated V2 snapshot for this rollback'
            return
        fi
        rr_source=$oldpack
        fresh=$("$rrdir/pack.sh" cache "$work/release" "$rr_source") || err 'Cannot open saved V2'
    else
        rr_source="$work/extension"
        fresh=$("$rrdir/pack.sh" fetch "$work/release" "$rr_source" "$oldpack") || err 'No usable V2 publication; current version retained'
        newhash=${fresh##*/}
        if [ "$oldhash" != "$newhash" ] || ! cmp -s "$oldpack/index.json" "$rr_source/index.json"; then
            rr_dirty=1;rr_slot=a
            if [ "$rr_prev" = a ];then rr_slot=b;fi
        fi
    fi
    rr_cache=$fresh
    if [ "$offline" = 0 ]; then
        lua "$rrdir/bundle.lua" manifest "$rr_source/manifest-v2.json" "$work/full-receipt" >/dev/null ||
            err 'The SRS feed does not match the complete canonical release'
        if [ -f /etc/mt3600be-routing/options.json ];then
            for profile in filters phishing;do
                case "$profile" in filters) flag=balanced_filter;;phishing) flag=phishing_active;;esac
                enabled=$(lua "$rrdir/options.lua" get "$flag")
                if [ "$enabled" != 1 ];then continue;fi
                want_filters=1
                filter_mode=$profile-prepare
                if [ "$action" = check ];then filter_mode=$profile-check;fi
                "$rrdir/pack.sh" "$filter_mode" "$work/release" "$rr_source" >/dev/null ||
                    err 'Matching filter extension unavailable. Keeping current release.'
            done
        fi
    fi
    lua "$rrdir/portable.lua" "$fresh" >"$work/portable.json" || err 'V2 portable profile invalid'
    "$core" check -c "$work/portable.json" >"$work/v2check.log" 2>&1 || err 'Installed sing-box does not accept V2 assets'
}
rr_stage() {
    local dest scratch
    if [ "$rr_dirty" = 1 ];then
        dest="$newdir/v2-$rr_slot"
        test ! -L "$dest" || err 'Unexpected V2 target'
        if [ -e "$dest" ];then
            # Only a verified inactive snapshot in this exact release directory may be retired here.
            test "$rr_slot" != "$rr_prev" && "$rrdir/pack.sh" list "$work/release" "$dest" >/dev/null || err 'Unrecognized inactive V2 slot'
            rm -f "$dest/index.json" "$dest/manifest-v2.json" "$dest/router-v2.tar.gz" "$dest/SHA256SUMS"
            rmdir "$dest"
        fi
        test "$(df -k "$newdir" | awk 'END{print $4}')" -gt 24576 || err 'Not enough free flash to retain a rollback'
        scratch=$(mktemp -d "$newdir/.v2-XXXXXXXX")
        cp -p "$rr_source/index.json" "$rr_source/manifest-v2.json" "$rr_source/router-v2.tar.gz" "$rr_source/SHA256SUMS" "$scratch/"
        "$rrdir/pack.sh" list "$work/release" "$scratch" >/dev/null || err 'V2 flash copy failed verification'
        mv "$scratch" "$dest"
        printf '%s\n' "$rr_slot" > "$work/v2-slot"
    fi
}
rr_switch() {
    if [ "$rr_dirty" = 1 ];then
        rr_switched=1
        copy_atomic "$work/v2-slot" "$newdir/v2-slot"
    fi
}
rr_unswitch() {
    if [ "$rr_switched" = 1 ] && [ "$new_pointer" = "$old_pointer" ];then
        if [ -z "$rr_prev" ]; then
            [ "$(cat "$newdir/v2-slot")" = "$rr_slot" ] && rm -f "$newdir/v2-slot"
            return
        fi
        printf '%s\n' "$rr_prev" > "$work/rr-previous"
        copy_atomic "$work/rr-previous" "$newdir/v2-slot" || return 1
    fi
}
rr_safe_slot() {
    local owner="$1" slotdir="$2"
    [ -d "$slotdir" ] && [ ! -L "$slotdir" ] && "$rrdir/pack.sh" list "$owner/release" "$slotdir" >/dev/null
}
