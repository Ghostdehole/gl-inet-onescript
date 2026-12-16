# Sourced by the locked updater only. Keep DAT out of the sing-box asset
# directory, even when both cores are installed. Do not change node selections.
rr_xray_prepare(){
    local dir="$base/xray" slot src key last= needed=0 size hash name tag
    [ -n "$old_pointer" ] && valid_pointer "$old_pointer" || err 'No verified current release'
    src="$base/$old_pointer"
    regular_file "$src/active-slot" || err 'No installed native slot'
    slot=$(cat "$src/active-slot")
    case "$slot" in a|b) ;; *) err 'Invalid active slot';; esac
    tag=$(head -n1 "$src/release")
    "$rrdir/pack.sh" list "$src/release" "$src/slot-$slot" >/dev/null || err 'Invalid active receipt'
    local manifest="$src/slot-$slot/router-manifest.json"
    if ! regular_file "$manifest";then manifest="$src/slot-$slot/manifest-v2.json";fi
    lua "$rrdir/bundle.lua" xray "$manifest" "$src/release" >"$work/dats"
    [ "$(wc -l <"$work/dats")" -eq 2 ] || err 'Incomplete Xray manifest'
    key=${old_pointer#*/}
    [ ! -L "$dir" ] && [ ! -L "$dir/$key" ] || err 'Invalid Xray store'
    if [ -L "$dir/current" ];then
        last=$(readlink "$dir/current")
        case "$last" in ''|*[!0-9a-f]*) err 'Unexpected Xray link';;esac
        [ "${#last}" = 64 ] && [ ! -L "$dir/$last" ] || err 'Invalid Xray target'
    elif [ -e "$dir/current" ];then err 'Unexpected Xray pointer';fi
    while read -r hash size name;do
        case "$name" in geosite.dat|geoip.dat) ;;*)err 'Bad Xray entry';;esac
        needed=$((needed+size))
    done < "$work/dats"
    [ "$(df -k /tmp |awk 'END{print $4}')" -gt $((needed/1024+65536)) ] || err 'Insufficient RAM for Xray verification'
    if [ ! -d "$dir/$key" ];then
        [ "$(df -k "$base" |awk 'END{print $4}')" -gt $((needed/1024+16384)) ] || err 'Insufficient Flash for independent Xray data'
    fi
    while read -r hash size name;do
        if [ -d "$dir/$key" ];then
            valid_download "$dir/$key/$name" "$hash" "$size" || err 'Changed Xray asset'
            cp "$dir/$key/$name" "$work/files/$name"
        elif [ -n "$last" ] && valid_download "$dir/$last/$name" "$hash" "$size";then
            cp "$dir/$last/$name" "$work/files/$name"
        else
            download "https://github.com/Ghostdehole/routing-rules/releases/download/$tag/$name" "$work/files/$name" "$size" "$hash"
        fi
        valid_download "$work/files/$name" "$hash" "$size" || err 'Broken Xray download'
    done < "$work/dats"
    cat >"$work/xray.json" <<'JSON'
{"outbounds":[{"tag":"check","protocol":"freedom"}],"routing":{"rules":[{"type":"field","domain":["geosite:cn","geosite:google","geosite:github","geosite:steam"],"outboundTag":"check"},{"type":"field","ip":["geoip:cn","geoip:us","geoip:telegram"],"outboundTag":"check"}]}}
JSON
    XRAY_LOCATION_ASSET="$work/files" /usr/bin/xray run -test -c "$work/xray.json" > "$work/xray.log" 2>&1 ||
        err 'Xray rejected both files or a required selector'
    cmp -s "$src/release" "$base/current/release" || err 'Active release changed'
    mkdir -p "$dir"
    if [ ! -d "$dir/$key" ];then
        disk_stage=$(mktemp -d "$dir/.tmp-XXXXXXXX")
        while read -r hash size name;do
            cp "$work/files/$name" "$disk_stage/$name"
            valid_download "$disk_stage/$name" "$hash" "$size" || err 'Xray flash copy failed verification'
        done < "$work/dats"
        cp "$work/dats" "$disk_stage/digests"
        mv "$disk_stage" "$dir/$key";disk_stage=
    fi
    regular_file "$dir/$key/digests" && cmp -s "$dir/$key/digests" "$work/dats" || err 'Xray receipt mismatch'
    if [ "$last" != "$key" ];then switch_link "$key" "$dir/current";fi
    echo "Verified $tag at $dir/current/. Primary, nodes and DNS unchanged."
    # Retire only our prior, unmodified pair. No recursive deletion of a store.
    if [ -n "$last" ] && [ "$last" != "$key" ] && regular_file "$dir/$last/digests";then
        rr_xray_retire "$dir/$last" || echo 'Retained unrecognized older Xray files.' >&2
    fi
}
rr_xray_retire(){
    local hash size name
    [ "$(wc -l <"$1/digests")" -eq 2 ] || return 1
    while read -r hash size name;do
        case "$name" in geosite.dat|geoip.dat) ;;*)return 1;;esac
        valid_download "$1/$name" "$hash" "$size" || return 1
    done <"$1/digests"
    [ "$(awk '{print $3}' "$1/digests"|sort -u|wc -l)" -eq 2 ] || return 1
    rm -f "$1/geosite.dat" "$1/geoip.dat" "$1/digests" && rmdir "$1"
}
