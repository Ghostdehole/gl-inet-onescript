#!/bin/sh
# Download the complete set from one immutable publication and promote it as a unit.
set -eu
umask 077
action=${1:-check}
case "$action" in check|install|update|rollback|rollback-check|resume|prepare-xray|recover|recover-boot|confirm-boot) ;; *) echo 'Use check, install, update, rollback-check, rollback, resume, prepare-xray or recover' >&2; exit 1;; esac
test "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be
base=/usr/share/routing-rules
active=/tmp/etc/passwall2/acl/acl_default.json
pkg=/etc/config/passwall2
ui=/www/luci-static/resources/pw2-platform/services.json
ui_target="$base/current/services.json"
scriptdir=$(CDPATH='' cd -- "$(dirname "$0")" && pwd -P)
helper=$scriptdir/release-helper.lua
. "$scriptdir/engine/transaction.sh"
. "$scriptdir/engine/journal.sh"
cleanup=0
test -r "$helper"
phase=0
err() { echo "$*" >&2; exit 1; }
unavailable() {
    if [ "$phase" = 0 ] && [ "$action" = update ] && [ -n "${RR_RELEASE_AFTER:-}" ]; then
        echo "$*" >&2
        exit 75
    fi
    err "$@"
}
lock=/tmp/routing-rules-update.lock
exec 8>"$lock"; flock -n 8 || unavailable 'A rule transaction is running'
for mark in /usr/bin/.mt3600be-sing-box /tmp/mt3600be-core-hold;do
    [ ! -e "$mark" ] && [ ! -L "$mark" ] || { echo 'Unconfirmed core switch' >&2;exit 77; }
done
# The apply watchdog takes this same lock to restore the settings. Never
# release its transition guard in the gap after the original process exits.
for mark in /tmp/mt3600be-routing/apply.????????/pending /tmp/mt3600be-routing/apply.????????/recovery;do
    [ ! -e "$mark" ] && [ ! -L "$mark" ] || { echo 'Settings recovery is unconfirmed' >&2;exit 77; }
done
work=$(mktemp -d /tmp/routing-rules.XXXXXXXX)
case "$work" in /tmp/routing-rules.????????) ;; *) exit 1;; esac
new_pointer=; old_pointer=; disk_stage=
offline=0
case "$action" in rollback|rollback-check) offline=1;; esac
sha() { local digest;digest=$(sha256sum "$1") || return 1;printf '%s\n' "${digest%% *}"; }
pending() {
    local changes
    changes=$(uci changes passwall2) && [ -z "$changes" ] || return 1
    # LuCI's authenticated RPC sessions can have their own staging directories.
    for delta in /var/run/rpcd/uci-*/passwall2 /tmp/run/rpcd/uci-*/passwall2; do
        [ ! -s "$delta" ] || return 1
    done
}
switch_link() {
    tmp_link="$base/.link-${work##*.}"
    test ! -e "$tmp_link" && test ! -L "$tmp_link" || return 1
    ln -s "$1" "$tmp_link" || return 1
    if ! lua "$helper" swap "$tmp_link" "$2"; then
        if [ -L "$tmp_link" ] && [ "$(readlink "$tmp_link")" = "$1" ]; then rm -f "$tmp_link"; fi
        return 1
    fi
}
semantic() { lua "$helper" semantic "$1" "$work/delta" > "$work/private.semantic" && sha "$work/private.semantic"; }
copy_atomic() {
    local scratch
    scratch=$(mktemp "${2%/*}/.routing-rules.XXXXXXXX") || return 1
    cp -p "$1" "$scratch" && mv -f "$scratch" "$2" || { rm -f "$scratch"; return 1; }
}
remember_edition() {
    # One small persistent record. Never reuse a successful check after
    # switching the active receipt, or re-activate a known bad edition.
    case "$action" in update|resume) ;; *) return 0;;esac
    if [ "$1" = failed ];then
        stamp=blocked
    elif [ -n "${RR_RELEASE_AFTER:-}" ];then
        stamp="$RR_RELEASE_AFTER"
    else
        if regular_file "$base/daily-state" && [ "$(cat "$base/daily-state")" = "blocked $new_pointer" ];then
            rm -f "$base/daily-state" || return 1
        fi
        return 0
    fi
    printf '%s %s\n' "$stamp" "$new_pointer" >"$work/daily-state" &&
        copy_atomic "$work/daily-state" "$base/daily-state"
}
runtime_ready() {
    # Share the service identity check with the health probe. A short-lived
    # "check -c <acl>" or an obsolete executable cannot confirm activation.
    [ -s "$active" ] && "$rrdir/state.sh" running || return 1
    { [ -z "$1" ] || lua "$helper" test "$active" >/dev/null 2>&1; } &&
        "$core" check -c "$active" > "$work/check.log" 2>&1
}
wait_runtime() {
    local i
    for i in $(seq 1 100); do runtime_ready "$1" && return 0; sleep 2; done
    return 1
}
catalog_ready() {
    curl -fsS --noproxy '*' --max-time 10 "http://127.0.0.1:8080/luci-static/resources/pw2-platform/services.json?version=$1" -o "$work/ui-http" &&
        cmp -s "$work/ui-http" "$2/services.json"
}
recovered_runtime() {
    timeout 175 /etc/init.d/passwall2 restart 8>&- 9>&- >"$work/rollback.log" 2>&1 || return 1
    verified_recovery
}
verified_recovery() {
    wait_runtime "$old_pointer" || return 1
    # A process can be alive while DNS or transparent proxying is broken.
    # Check the same data path as activation for managed native releases.
    if [ -n "$old_pointer" ] && [ -e "$base/current/active-slot" ];then
        regular_file "$base/current/active-slot" &&
            "$rrdir/health.sh" >>"$work/rollback.log" 2>&1 || return 1
        if [ "$missing_ui" = 0 ] || [ "$recovery_only" = 1 ]; then
            catalog_ready "$(head -n1 "$base/current/release")" "$base/current" || return 1
        fi
    fi
}
finish() {
    code=$?
    trap - EXIT HUP INT TERM
    set +e
    if [ "$code" -ne 0 ] && [ "$phase" -gt 0 ]; then
        remember_edition failed
        if rr_reconcile && recovered_runtime && rr_consistent && rr_disarm; then
            code=79
        else
            echo 'Activation failed. Recovery files, restart or data path failed verification; service recovery is unconfirmed.' >&2
            code=77
        fi
    fi
    # An unconfirmed recovery deliberately keeps the timeout-bound guard.
    if [ "$rr_guard" = 1 ] && [ "$code" != 77 ];then rr_release_guard || code=78;fi
    if [ "$code" = 79 ];then
        echo 'Activation failed; previous configuration restored and running again.' >&2
    fi
    if [ "$cleanup" = 1 ] && [ ! -e "$journal" ] && [ ! -L "$journal" ];then
        "$rrdir/prune.sh" pending || echo 'Pending filter cleanup deferred' >&2
    fi
    if [ -n "$disk_stage" ] && [ -d "$disk_stage" ]; then
        case "$disk_stage" in "$base"/releases/.tmp-????????|"$base"/xray/.tmp-????????) rm -rf "$disk_stage";; esac
    fi
    if [ "$code" -eq 0 ] || [ "$phase" = 0 ]; then rm -rf "$work"; else echo "Diagnostics in $work" >&2; fi
    flock -u 8
    exit "$code"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/delta" "$work/files" "$work/cfg" "$work/old"
core=$(uci -q get 'passwall2.@global_app[0].sing_box_file' || :)
core=${core:-sing-box}
pointer_name() {
    [ "${1%/*}" = releases ] && [ "${#1}" -eq 73 ] || return 1
    case "${1#*/}" in *[!0-9a-f]*) return 1;; esac
}
regular_file() { [ -f "$1" ] && [ ! -L "$1" ]; }
valid_pointer() {
    pointer_name "$1" || return 1
    [ -d "$base/$1" ] && [ ! -L "$base/$1" ] && regular_file "$base/$1/release" && [ "$(sha "$base/$1/release")" = "${1#*/}" ]
}
[ ! -L "$base" ] && [ ! -L "$base/releases" ] || err 'Unexpected release store symlink'
case "$action" in check|rollback-check|prepare-xray) ;; *) cleanup=1;;esac
if [ -e "$journal" ] || [ -L "$journal" ];then
    # Never run a second transaction against an unconfirmed pair. Recovery
    # works with no active ACL, no network and a paused update schedule.
    case "$action" in
        recover-boot)
            "$rrdir/gate.sh" on && rr_reconcile && exit 0 ;;
        confirm-boot)
            if regular_file "$ready" && rr_read && rr_consistent && verified_recovery &&
                rr_consistent && rr_disarm;then
                rr_release_guard || exit 78
                echo restored
                exit 0
            fi ;;
        recover)
            if "$rrdir/gate.sh" on && rr_reconcile && recovered_runtime &&
                rr_consistent && rr_disarm;then
                rr_release_guard || exit 78
                echo restored
                exit 0
            fi ;;
    esac
    echo 'Unfinished transaction. Service recovery is unconfirmed. Run update-release.sh recover.' >&2
    exit 77
fi
if [ "$cleanup" = 1 ];then
    rr_sweep || err 'Unrecognized transaction staging area'
    if [ -e /tmp/rr2-mt3600be-gate ];then rr_release_guard || exit 78;fi
fi
case "$action" in recover|recover-boot|confirm-boot) exit 0;; esac
pending || err 'Unapplied PassWall2 configuration'
[ "$offline" = 1 ] || [ "$action" = prepare-xray ] || test -s "$active" || err 'PassWall2 must be running'
regular_file "$pkg" || err 'Unexpected PassWall2 configuration path'
config_hash=$(sha "$pkg")
old_assets=$(uci -q get 'passwall2.@global_rules[0].v2ray_location_asset' || echo /usr/share/v2ray/)
case "$old_assets" in /usr/share/v2ray|/usr/share/v2ray/) old_assets=/usr/share/v2ray;;
  "$base/current"|"$base/current/") old_assets="$base/current";; *) err 'Unexpected existing Geo data directory';; esac
recovery_only=0
first_install=0
missing_ui=0
if [ -L "$base/current" ]; then
    old_pointer=$(readlink "$base/current")
    if ! valid_pointer "$old_pointer"; then
        [ "$offline" = 1 ] && pointer_name "$old_pointer" && [ ! -L "$base/$old_pointer" ] &&
            { [ ! -e "$base/$old_pointer" ] || { [ -d "$base/$old_pointer" ] && [ ! -e "$base/$old_pointer/release" ]; }; } || err 'Unknown release link'
        recovery_only=1
    elif [ "$offline" = 1 ]; then
        tail -n +2 "$base/$old_pointer/release" > "$work/current-manifest"
        while read -r digest size file; do
            case "$file" in geosite.dat|geoip.dat|policy.json|catalog.json|ads.srs|cn-supplement.srs|education-direct.srs) ;; *) err 'Unexpected asset name in installed manifest';; esac
            if ! regular_file "$base/$old_pointer/$file" || [ "$(sha "$base/$old_pointer/$file")" != "$digest" ]; then
                recovery_only=1;break
            fi
        done < "$work/current-manifest"
    fi
    [ "$old_assets" = "$base/current" ] || err 'Existing release link is not the active Geo data'
    [ "$action" != install ] || err 'Already installed'
elif [ -e "$base/current" ]; then err 'Unexpected current directory'
elif [ "$offline" = 1 ] && [ "$old_assets" = "$base/current" ]; then recovery_only=1
elif [ "$action" != install ] && [ "$action" != check ]; then err 'Initialize with install first'
else first_install=1; fi
if [ "$first_install" = 1 ]; then
    [ -f "$ui" ] && [ ! -L "$ui" ] || err 'Platform UI must be installed first'
    cp -p "$ui" "$work/original-ui"
elif [ -L "$ui" ]; then
    [ "$(readlink "$ui")" = "$ui_target" ] || err 'Platform catalogue link was changed'
elif [ ! -e "$ui" ]; then
    missing_ui=1
else err 'Platform catalogue link was changed'; fi
if [ "$action" != prepare-xray ];then
    [ "$core" = "$rrdir/launch.sh" ] && "$rrdir/state.sh" integrity || err 'Incompatible adapter or upstream package; no changes made'
fi
if [ "$action" = update ] && [ -f "$base/paused" ]; then echo 'Updates are paused after a manual rollback; run resume to follow latest again'; exit 0; fi

# Local PassWall2 runtime files describe the SOCKS inbounds. Read only their
# loopback ports, and only after a direct request failed.
proxy_ports() {
    local c
    for c in /tmp/etc/passwall2/nodesocks_default_*.json; do
        regular_file "$c" && [ -s "$c" ] || continue
        ucode -e 'let j=json(require("fs").readfile(ARGV[0])); for(let i in j.inbounds) if((i.protocol=="socks"||i.type=="socks")&&i.listen=="127.0.0.1"){let p=i.port||i.listen_port; if(type(p)=="int"&&p>=1&&p<=65535)printf("%d\n",p);}' "$c" 2>/dev/null || :
    done | sort -nu
}
valid_download() {
    regular_file "$1" || return 1
    if [ "$2" = manifest ]; then lua "$helper" manifest "$1" "$rrdir/bundle.lua" > "$work/release.candidate"
    else [ "$(wc -c < "$1")" -eq "$3" ] && [ "$(sha "$1")" = "$2" ]; fi
}
download() {
    local url="$1" file="$2" limit="$3" expected="$4" port seconds=45
    if [ "$expected" != manifest ]; then
        # Budget verified assets at 16 KiB/s plus connection overhead.
        seconds=$((30 + (limit + 16383) / 16384))
        [ "$seconds" -ge 60 ] || seconds=60
        [ "$seconds" -le 1800 ] || seconds=1800
    fi
    set -- -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 12 --max-time "$seconds" \
        --speed-limit 1024 --speed-time 30 --max-filesize "$limit" -o "$file.part" "$url"
    if curl -q --noproxy '*' "$@" && valid_download "$file.part" "$expected" "$limit"; then mv "$file.part" "$file"; return; fi
    for port in $(proxy_ports); do
        case "$port" in ''|*[!0-9]*) continue;; esac
        rm -f "$file.part"
        if curl -q --proxy "socks5h://127.0.0.1:$port" --noproxy '' "$@" && valid_download "$file.part" "$expected" "$limit"; then
            echo 'Verified rule download through local PassWall2.' >&2
            mv "$file.part" "$file"; return
        fi
    done
    unavailable 'Unable to download and verify the official rule release over the direct or local PassWall2 route.'
}
if [ "$action" = prepare-xray ];then
    . "$rrdir/xray.sh"
    rr_xray_prepare
    exit 0
fi
if [ "$action" = rollback ] || [ "$action" = rollback-check ]; then
    previous=$(readlink "$base/previous") || err 'No previous subscription release available'
    valid_pointer "$previous" || err 'Invalid previous release'
    cp "$base/$previous/release" "$work/release"
    source_dir="$base/$previous"
else
    download https://api.github.com/repos/Ghostdehole/routing-rules/releases/latest "$work/meta" 1048576 manifest
    mv "$work/release.candidate" "$work/full-receipt"
    awk 'NR==1 || ($3!="geosite.dat" && $3!="geoip.dat")' "$work/full-receipt" >"$work/release"
    [ "$(wc -l <"$work/release")" -eq 6 ] || unavailable 'Incomplete native receipt'
    source_dir=$old_assets
fi
tag=$(head -n 1 "$work/release")
tail -n +2 "$work/release" > "$work/expected"
# The receipt is content-addressed. Seven-asset snapshots remain valid offline.
new_pointer=releases/$(sha "$work/release")
if [ "$action" = update ] && [ -n "${RR_RELEASE_AFTER:-}" ] &&
   [ "$(cat "$base/daily-state" 2>/dev/null || :)" = "blocked $new_pointer" ];then
    exit 76
fi
newdir="$base/$new_pointer"
cached=
if [ "$offline" = 0 ] && [ -d "$newdir" ] && [ ! -L "$newdir" ] &&
   regular_file "$newdir/release" && cmp -s "$newdir/release" "$work/release"; then
    cached="$newdir"
fi
derive_catalog() {
    ucode -e 'let fs=require("fs"),rows=[];for(let f in ["policy.json","catalog.json"])for(let r in json(fs.readfile(ARGV[0]+"/"+f)))if(!r.locked&&!r.private)push(rows,r);print(sprintf("%J",rows));' "$1" > "$2" &&
    ucode -e 'let rows=json(require("fs").readfile(ARGV[0]));if(length(rows)<900 || type(rows[0].ips)!="array")exit(1);' "$2"
}
rr_preflight
validate_references() {
    lua "$helper" references "$work/cfg" "$work/delta" > "$work/references"
    if ! grep -Eq ' (geosite|geoip)\.dat$' "$work/release"; then
        lua "$rrdir/bundle.lua" references "$(rr_manifest "$rr_source")" "$work/release" "$rr_cache" "$work/references" ||
            err 'A selected Geo label is unavailable. Previous rules retained.'
    fi
}
if ! grep -Eq ' (geosite|geoip)\.dat$' "$work/release"; then
    for name in geosite.dat geoip.dat;do
        [ ! -e "$newdir/$name" ] && [ ! -L "$newdir/$name" ] || err 'Unexpected DAT in the native store. Refusing to mix releases.'
    done
fi
repair_ui=0
filter_current() {
    [ "${want_filters:-0}" = 1 ] || return 0
    [ "$(lua "$rrdir/bridge.lua" run "$active")" = verified ]
}
if [ "$old_pointer" = "$new_pointer" ]; then
    while read -r hash size name; do valid_download "$base/current/$name" "$hash" "$size" || err 'An installed asset was changed outside the updater'; done < "$work/expected"
    derive_catalog "$base/current" "$work/expected-ui" || err 'Unable to regenerate the current platform catalogue'
    if ! cmp -s "$base/current/services.json" "$work/expected-ui"; then repair_ui=1; fi
    if [ "$repair_ui" = 1 ] || [ "$missing_ui" = 1 ]; then
        case "$action" in check) err 'Current release needs derived catalogue repair; run update';; esac
    elif [ "$rr_dirty" = 0 ] && filter_current && { [ "$offline" = 0 ] && [ ! -s "$base/current/active-slot" ] || runtime_ready "$old_pointer"; }; then
        # The user may have changed a node, Geo label or update owner since the last run.
        cp -p "$pkg" "$work/cfg/passwall2"
        # A new adapter can repair the layout even when the feed has not
        # changed. Preview only in tmpfs. Activation still goes through the
        # complete transaction with the original config available for undo.
        current_ads=absent
        if [ -s "$base/current/ads.srs" ]; then current_ads=present; fi
        lua "$helper" ads "$work/cfg" "$work/delta" "$current_ads" "$base/current"
        test "$config_hash" = "$(sha "$pkg")" && pending || err 'PassWall2 changed during verification'
        if cmp -s "$pkg" "$work/cfg/passwall2"; then
            validate_references
            test "$config_hash" = "$(sha "$pkg")" && pending || err 'PassWall2 changed during verification'
            if [ "$action" = resume ]; then rm -f "$base/paused"; fi
            if [ "$action" = rollback ]; then : > "$base/paused"; fi
            remember_edition success
            echo "Already current: $tag";exit 0
        fi
    fi
fi
while read -r hash size name; do
    if [ -n "$cached" ] && valid_download "$cached/$name" "$hash" "$size"; then cp "$cached/$name" "$work/files/$name"
    elif valid_download "$source_dir/$name" "$hash" "$size"; then cp "$source_dir/$name" "$work/files/$name"
    elif [ -n "$rr_cache" ] && valid_download "$rr_cache/objects/$hash" "$hash" "$size"; then cp "$rr_cache/objects/$hash" "$work/files/$name"
    elif [ "$action" = rollback ] || [ "$action" = rollback-check ]; then err "Stored previous release failed checksum: $name"
    else download "https://github.com/Ghostdehole/routing-rules/releases/download/$tag/$name" "$work/files/$name" "$size" "$hash"; fi
    [ "$(wc -c < "$work/files/$name")" -eq "$size" ] && [ "$(sha "$work/files/$name")" = "$hash" ] || err "Broken release asset: $name"
done < "$work/expected"
ads=absent
if [ -f "$work/files/ads.srs" ]; then ads=present
elif [ "$action" != rollback ] && [ "$action" != rollback-check ] && [ -n "$old_pointer" ] && [ -s "$old_assets/ads.srs" ]; then err 'Latest release is missing its advertised ad database'
fi
lua "$helper" catalog "$work/files"
derive_catalog "$work/files" "$work/files/services.json"
# No DAT conversion and no mutation of PassWall2's cache. The authenticated
# object graph was decoded by the installed sing-box in rr_preflight.
cp -p "$pkg" "$work/cfg/passwall2";cp -p "$pkg" "$work/old/passwall2"
if [ "$first_install" = 1 ]; then
    lua "$helper" config "$work/cfg" "$work/delta" "$work/files"
    lua "$helper" sync "$work/cfg" "$work/delta" "$ui" "$work/files" ui
elif [ "$recovery_only" = 0 ]; then
    lua "$helper" sync "$work/cfg" "$work/delta" "$old_assets" "$work/files" update "$work/egress-delta"
else
    echo 'Current release snapshot unavailable; keeping current UCI choices and validating the previous release offline.' >&2
fi
lua "$helper" ads "$work/cfg" "$work/delta" "$ads" "$work/files"
validate_references
semantic "$work/cfg" > "$work/new.sha"
lua "$helper" selections "$work/old" "$work/cfg" "$work/delta" "$work/egress-delta"
test "$config_hash" = "$(sha "$pkg")" && pending || err 'PassWall2 changed during verification'
if [ "$action" = check ] || [ "$action" = rollback-check ]; then echo "Verified $tag, $(wc -l < "$work/expected") assets, active groups, platform catalogue, validated package and UCI preview"; exit 0; fi
if [ ! -d "$base/releases" ]; then mkdir -p "$base/releases"; fi
[ ! -L "$newdir" ] || err 'Unexpected stored release symlink'
if [ ! -d "$newdir" ]; then
    [ ! -e "$newdir" ] || err 'Unexpected stored release path'
    disk_stage=$(mktemp -d "$base/releases/.tmp-XXXXXXXX")
    while read -r hash size name; do
        if [ -n "$old_pointer" ] && regular_file "$old_assets/$name" && cmp -s "$work/files/$name" "$old_assets/$name" && ln "$old_assets/$name" "$disk_stage/$name" 2>/dev/null; then :; else cp "$work/files/$name" "$disk_stage/$name"; fi
        test "$(sha "$disk_stage/$name")" = "$hash"; chmod 644 "$disk_stage/$name"
    done < "$work/expected"
    cp "$work/files/services.json" "$disk_stage/services.json";chmod 644 "$disk_stage/services.json"
    cp "$work/release" "$disk_stage/release";chmod 644 "$disk_stage/release";chmod 755 "$base" "$base/releases" "$disk_stage";mv "$disk_stage" "$newdir";disk_stage=
else
    regular_file "$newdir/release" && cmp -s "$newdir/release" "$work/release" || err 'Stored release manifest differs'
    while read -r hash size name; do valid_download "$newdir/$name" "$hash" "$size" || err "Stored release asset differs: $name"; done < "$work/expected"
    [ ! -L "$newdir/services.json" ] || err 'Unexpected catalogue symlink'
    if ! cmp -s "$newdir/services.json" "$work/files/services.json"; then
        [ ! -L "$newdir/services.json" ] && { [ ! -e "$newdir/services.json" ] || [ -f "$newdir/services.json" ]; } || err 'Unexpected catalogue file type'
        chmod 644 "$work/files/services.json"; copy_atomic "$work/files/services.json" "$newdir/services.json"
    fi
fi
rr_stage
test "$config_hash" = "$(sha "$pkg")" && pending || err 'New user edits before activation; leaving current version active'
rr_begin
if [ "$config_hash" != "$(sha "$pkg")" ] || ! pending;then
    rr_disarm || exit 77
    err 'New user edits before activation; leaving current version active'
fi
rr_guard=1
if ! "$rrdir/gate.sh" on;then
    rr_disarm || exit 77
    err 'Transition guard rejected; leaving current version active'
fi
rr_switch
switch_link "$new_pointer" "$base/current"
if [ "$first_install" = 1 ] || [ "$missing_ui" = 1 ]; then
    if [ "$first_install" = 1 ]; then test "$(sha "$ui")" = "$(sha "$work/original-ui")" || err 'Platform UI changed during preparation'
    else [ ! -e "$ui" ] && [ ! -L "$ui" ] || err 'Platform UI changed during preparation'; fi
    tmp_ui="$ui.new-${work##*.}";test ! -e "$tmp_ui" && test ! -L "$tmp_ui"
    ln -s "$ui_target" "$tmp_ui";lua "$helper" swap "$tmp_ui" "$ui"
fi
if ! cmp -s "$work/cfg/passwall2" "$pkg"; then
    test "$config_hash" = "$(sha "$pkg")" && pending || err 'New user edits before UCI write; cancelling'
    phase=3
    copy_atomic "$work/cfg/passwall2" "$pkg"
fi
rr_marker
timeout 175 /etc/init.d/passwall2 restart 8>&- 9>&- > "$work/start.log" 2>&1
wait_runtime "$new_pointer" || err 'New PassWall2 runtime failed verification'
if [ -f "$base/current/active-slot" ]; then
    "$rrdir/health.sh" || err 'native data path failed validation'
fi
lua "$helper" selections "$work/old" /etc/config "$work/delta" "$work/egress-delta"
catalog_ready "$tag" "$newdir" || err 'LuCI cannot serve the new platform catalogue'
if [ "$recovery_only" = 0 ] && [ -n "$old_pointer" ] && [ "$old_pointer" != "$new_pointer" ]; then switch_link "$old_pointer" "$base/previous"; fi
if [ "$action" = rollback ]; then : > "$base/paused"; elif [ "$action" = resume ]; then rm -f "$base/paused"; fi
[ "$(semantic /etc/config)" = "$(cat "$work/new.sha")" ] && pending || err 'Unexpected concurrent edit during activation'
rr_disarm || { echo recovery_unconfirmed >&2;exit 77; }
if rr_release_guard;then
    remember_edition success || echo 'Daily checkpoint unavailable. Check again next hour.' >&2
fi
# Keep the original until startup, DNS, routes, UCI selections and HTTP have
# all passed. Explicit offline recovery may still need its original pointer.
if [ "$offline" = 0 ] && [ -L "$base/previous" ]; then
    old_link=$(readlink "$base/previous")
    if valid_pointer "$old_link" && [ "$(readlink "$base/current")" = "$new_pointer" ]; then
        rm -f "$base/previous"
    fi
fi
# Only retire complete, verified managed directories.
retirable() {
    local dir="$1" hash size name path
    tail -n +2 "$dir/release" > "$work/retire-assets" || return 1
    while read -r hash size name; do
        case "$name" in geosite.dat|geoip.dat|policy.json|catalog.json|ads.srs|cn-supplement.srs|education-direct.srs) ;; *) return 1;; esac
        [ -f "$dir/$name" ] && [ ! -L "$dir/$name" ] && [ "$(sha "$dir/$name")" = "$hash" ] || return 1
    done < "$work/retire-assets"
    for path in "$dir"/* "$dir"/.[!.]* "$dir"/..?*; do
        [ -e "$path" ] || [ -L "$path" ] || continue
        case "${path##*/}" in
            slot-a|slot-b) rr_safe_slot "$dir" "$path" || return 1;;
            active-slot) regular_file "$path" && grep -qx '[ab]' "$path" || return 1;;
            release|services.json) [ -f "$path" ] && [ ! -L "$path" ] || return 1;;
            *) awk -v wanted="${path##*/}" '$3==wanted {found=1} END {exit !found}' "$work/retire-assets" || return 1;; esac
    done
    derive_catalog "$dir" "$work/retire-ui" && cmp -s "$dir/services.json" "$work/retire-ui"
}
for dir in "$base"/releases/*; do
    [ -d "$dir" ] && [ ! -L "$dir" ] && [ -f "$dir/release" ] || continue
    name=${dir##*/}; [ "${#name}" = 64 ] && [ "$(sha "$dir/release")" = "$name" ] || continue
    if [ "$dir" != "$newdir" ] && [ "$dir" != "$base/$(readlink "$base/previous" || :)" ]; then
        if retirable "$dir"; then rm -rf "$dir"; else echo "Retaining changed release directory: $name" >&2; fi
    fi
done
"$rrdir/prune.sh" || echo 'Verified cache cleanup deferred' >&2
if [ "$rr_guard" = 1 ];then rr_guard=0;exit 78;fi
echo "Installed $tag; sing-box runtime and platform catalogue verified."
