# Sourced exclusively by the version-locked canonical updater under its existing flock.
rrdir="$scriptdir/engine"
rr_dirty=0
rr_prev=
rr_switched=0
rr_slot=
rr_guard=0
rr_source=
rr_cache=
rr_manifest() {
    if regular_file "$1/router-manifest.json"; then
        printf '%s\n' "$1/router-manifest.json"
    else
        regular_file "$1/manifest-v2.json" && printf '%s\n' "$1/manifest-v2.json"
    fi
}
rr_preflight() {
    local oldpack= oldhash= fresh= newhash= profile flag enabled filter_mode digest bytes
    want_filters=0
    if [ -e "$newdir/active-slot" ] || [ -L "$newdir/active-slot" ];then
        regular_file "$newdir/active-slot" || err 'Unexpected native slot'
        rr_prev=$(cat "$newdir/active-slot")
        case "$rr_prev" in a|b) ;; *) err 'Invalid original native slot';; esac
        oldpack="$newdir/slot-$rr_prev"
        oldhash=$("$rrdir/pack.sh" list "$work/release" "$oldpack") || err 'Current native pair failed verification'
    fi
    if [ "$offline" = 1 ];then
        if [ -z "$oldpack" ];then
            grep -Fxq "$tag" /etc/mt3600be-routing/legacy-releases || err 'No validated native snapshot for this rollback'
            return
        fi
        rr_source=$oldpack
        fresh=$("$rrdir/pack.sh" cache "$work/release" "$rr_source") || err 'Cannot open saved native pack'
    else
        rr_source="$work/extension"
        lua "$rrdir/bundle.lua" receipt "$work/meta" "$tag" >"$work/seal" ||
            unavailable 'Missing release receipt. Keeping current release.'
        read -r digest bytes <"$work/seal" || unavailable 'Invalid receipt metadata'
        download "https://github.com/Ghostdehole/routing-rules/releases/download/$tag/release.json" "$work/release.json" "$bytes" "$digest"
        lua "$rrdir/bundle.lua" receipt "$work/meta" "$tag" "$work/release.json" >"$work/pins" ||
            unavailable 'Mixed publication. Keeping current release.'
        fresh=$("$rrdir/pack.sh" fetch "$work/release" "$rr_source" "$oldpack" "$work/pins") || unavailable 'No usable publication; current version retained'
        newhash=${fresh##*/}
        if [ "$oldhash" != "$newhash" ] || ! cmp -s "$oldpack/index.json" "$rr_source/index.json" ||
            ! cmp -s "$oldpack/pins" "$work/pins"; then
            rr_dirty=1;rr_slot=a
            if [ "$rr_prev" = a ];then rr_slot=b;fi
        fi
    fi
    rr_cache=$fresh
    if [ "$offline" = 0 ]; then
        lua "$rrdir/bundle.lua" manifest "$rr_source/router-manifest.json" "$work/full-receipt" >/dev/null ||
            err 'The SRS feed does not match the complete canonical release'
        if [ -f /etc/mt3600be-routing/options.json ];then
            for profile in filters phishing;do
                case "$profile" in filters) flag=balanced_filter;;phishing) flag=phishing_active;;esac
                enabled=$(lua "$rrdir/options.lua" get "$flag")
                if [ "$enabled" != 1 ];then continue;fi
                want_filters=1
                filter_mode=$profile-prepare
                if [ "$action" = check ];then filter_mode=$profile-check;fi
                "$rrdir/pack.sh" "$filter_mode" "$work/release" "$rr_source" "$work/pins" >/dev/null ||
                    unavailable 'Matching filter extension unavailable. Keeping current release.'
            done
        fi
    fi
    lua "$rrdir/portable.lua" "$fresh" >"$work/portable.json" || err 'native portable profile invalid'
    "$core" check -c "$work/portable.json" >"$work/v2check.log" 2>&1 || err 'Installed sing-box does not accept native assets'
}
rr_stage() {
    local dest scratch
    if [ "$rr_dirty" = 1 ];then
        dest="$newdir/slot-$rr_slot"
        test ! -L "$dest" || err 'Unexpected native target'
        if [ -e "$dest" ];then
            # Only a verified inactive snapshot in this exact release directory may be retired here.
            test "$rr_slot" != "$rr_prev" && "$rrdir/pack.sh" list "$work/release" "$dest" >/dev/null || err 'Unrecognized inactive native slot'
            rm -f "$dest/index.json" "$dest/manifest-v2.json" "$dest/router-v2.tar.gz" "$dest/SHA256SUMS" "$dest/router-manifest.json" "$dest/router.tar.gz" "$dest/pins"
            rmdir "$dest"
        fi
        test "$(df -k "$newdir" | awk 'END{print $4}')" -gt 24576 || err 'Not enough free flash to retain a rollback'
        (
            scratch=$(mktemp -d "$newdir/.slot-XXXXXXXX") || exit 1
            trap 'if [ -d "$scratch" ] && [ ! -L "$scratch" ]; then
                rm -f "$scratch/index.json" "$scratch/router-manifest.json" "$scratch/router.tar.gz" "$scratch/SHA256SUMS" "$scratch/pins"
                rmdir "$scratch"
            fi' EXIT
            cp -p "$rr_source/index.json" "$rr_source/router-manifest.json" "$rr_source/router.tar.gz" "$rr_source/SHA256SUMS" "$work/pins" "$scratch/" || exit 1
            "$rrdir/pack.sh" list "$work/release" "$scratch" >/dev/null || exit 1
            [ ! -e "$dest" ] && [ ! -L "$dest" ] || exit 1
            mv "$scratch" "$dest"
        ) || err 'native flash copy failed verification'
        printf '%s\n' "$rr_slot" > "$work/active-slot"
    fi
}
rr_switch() {
    if [ "$rr_dirty" = 1 ];then
        rr_switched=1
        copy_atomic "$work/active-slot" "$newdir/active-slot"
    fi
}
rr_unswitch() {
    local selector current
    if [ "$rr_switched" = 1 ] && [ "$new_pointer" = "$old_pointer" ];then
        selector="$newdir/active-slot"
        [ ! -L "$selector" ] || return 1
        # rr_switch arms recovery before the atomic write. A failed write may
        # already have left the original state intact.
        if [ ! -e "$selector" ];then [ -z "$rr_prev" ];return;fi
        regular_file "$selector" || return 1
        current=$(cat "$selector") || return 1
        if [ -n "$rr_prev" ] && [ "$current" = "$rr_prev" ];then return 0;fi
        [ "$current" = "$rr_slot" ] || return 1
        if [ -z "$rr_prev" ]; then
            rm -f "$selector" && [ ! -e "$selector" ] && [ ! -L "$selector" ]
            return
        fi
        printf '%s\n' "$rr_prev" > "$work/rr-previous" || return 1
        copy_atomic "$work/rr-previous" "$selector" || return 1
        regular_file "$selector" && cmp -s "$work/rr-previous" "$selector"
    fi
}
rr_safe_slot() {
    local owner="$1" slotdir="$2"
    [ -d "$slotdir" ] && [ ! -L "$slotdir" ] && "$rrdir/pack.sh" list "$owner/release" "$slotdir" >/dev/null
}
