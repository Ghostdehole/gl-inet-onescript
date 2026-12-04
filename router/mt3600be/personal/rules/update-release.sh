#!/bin/sh
# Download the complete set from one immutable publication and promote it as a unit.
set -eu
umask 077
action=${1:-check}
case "$action" in check|install|update|rollback|rollback-check|resume) ;; *) echo 'Use check, install, update, rollback-check, rollback or resume' >&2; exit 1;; esac
test "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be
base=/usr/share/routing-rules
cache=/tmp/etc/passwall2_tmp/singbox_srss
active=/tmp/etc/passwall2/acl/acl_default.json
pkg=/etc/config/passwall2
ui=/www/luci-static/resources/pw2-platform/catalog-v1.json
ui_target="$base/current/catalog-v1.json"
scriptdir=$(CDPATH='' cd -- "$(dirname "$0")" && pwd -P)
helper=$scriptdir/release-helper.lua
test -r "$helper"
lock=/tmp/routing-rules-update-v2.lock
exec 8>"$lock"; flock -n 8 || { echo 'A rule transaction is running'; exit 1; }
work=$(mktemp -d /tmp/routing-rules.XXXXXXXX)
case "$work" in /tmp/routing-rules.????????) ;; *) exit 1;; esac
new_pointer=; old_pointer=; disk_stage=; phase=0
err() { echo "$*" >&2; exit 1; }
sha() { sha256sum "$1" | cut -d' ' -f1; }
pending() {
    [ -z "$(uci changes passwall2)" ] || return 1
    # LuCI's authenticated RPC sessions can have their own staging directories.
    for delta in /var/run/rpcd/uci-*/passwall2 /tmp/run/rpcd/uci-*/passwall2; do
        [ ! -s "$delta" ] || return 1
    done
}
switch_link() {
    tmp_link="$base/.link-${work##*.}"
    test ! -e "$tmp_link" && test ! -L "$tmp_link"
    ln -s "$1" "$tmp_link"
    lua "$helper" swap "$tmp_link" "$2"
}
semantic() { lua "$helper" semantic "$1" "$work/delta" > "$work/private.semantic" && sha "$work/private.semantic"; }
copy_atomic() {
    local scratch
    scratch=$(mktemp "${2%/*}/.routing-rules.XXXXXXXX")
    cp -p "$1" "$scratch" && mv -f "$scratch" "$2" || { rm -f "$scratch"; return 1; }
}
finish() {
    code=$?
    trap - EXIT HUP INT TERM
    set +e
    if [ "$code" -ne 0 ] && [ "$phase" -gt 0 ]; then
        if [ "$phase" -ge 3 ] && [ -f "$work/old/passwall2" ]; then
            live_semantic=$(semantic /etc/config)
            if [ "$live_semantic" != "$(cat "$work/new.sha")" ] && [ "$live_semantic" != "$(semantic "$work/old")" ]; then
                echo "Unexpected concurrent edit; leaving the matching live assets in place. Protected backup $work/old/passwall2" >&2
                return "$code"
            fi
        fi
        if [ "$phase" -ge 1 ]; then
            curr=$(readlink "$base/current")
            if [ "$curr" = "$new_pointer" ]; then
                if [ -n "$old_pointer" ]; then switch_link "$old_pointer" "$base/current"; else rm -f "$base/current"; fi
            fi
        fi
        if [ "$phase" -ge 2 ] && [ -d "$work/old-cache" ]; then
            if [ -d "$cache" ]; then mv "$cache" "$work/failed-cache"; fi
            mv "$work/old-cache" "$cache"
        elif [ "$phase" -ge 2 ] && [ "$had_cache" = 0 ] && [ -d "$cache" ] && [ ! -L "$cache" ]; then
            mv "$cache" "$work/failed-cache"
        fi
        if [ -L "$ui" ] && [ "$(readlink "$ui")" = "$ui_target" ] && [ -f "$work/original-ui" ]; then
            rm -f "$ui";copy_atomic "$work/original-ui" "$ui"
        fi
        if [ "$phase" -ge 3 ] && [ -f "$work/old/passwall2" ]; then
            live_semantic=$(semantic /etc/config)
            if [ "$live_semantic" = "$(cat "$work/new.sha")" ]; then
                copy_atomic "$work/old/passwall2" "$pkg"
            fi
        fi
        /etc/init.d/passwall2 restart 8>&- >"$work/rollback.log" 2>&1
        echo 'Failed validation; previous rule assets restored.' >&2
    fi
    if [ -n "$disk_stage" ] && [ -d "$disk_stage" ]; then
        case "$disk_stage" in "$base"/releases/.tmp-????????) rm -rf "$disk_stage";; esac
    fi
    if [ "$code" -eq 0 ] || [ "$phase" = 0 ]; then rm -rf "$work"; else echo "Diagnostics in $work" >&2; fi
    flock -u 8
}
trap finish EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/delta" "$work/files" "$work/cache" "$work/cfg" "$work/old"
pending || err 'Unapplied PassWall2 configuration'
test ! -L "$cache" && test -s "$active" || err 'PassWall2 must be running'
had_cache=0
if [ -d "$cache" ]; then had_cache=1
elif [ -e "$cache" ] || [ -L "$base/current" ]; then err 'Unexpected or missing active rule cache'; fi
config_hash=$(sha "$pkg")
old_assets=$(uci -q get 'passwall2.@global_rules[0].v2ray_location_asset' || echo /usr/share/v2ray/)
case "$old_assets" in /usr/share/v2ray|/usr/share/v2ray/) old_assets=/usr/share/v2ray;;
  "$base/current"|"$base/current/") old_assets="$base/current";; *) err 'Unexpected existing Geo data directory';; esac
valid_pointer() {
    [ "${1%/*}" = releases ] && [ "${#1}" -eq 73 ] || return 1
    case "${1#*/}" in *[!0-9a-f]*) return 1;; esac
    [ -d "$base/$1" ] && [ ! -L "$base/$1" ] && [ "$(sha "$base/$1/release")" = "${1#*/}" ]
}
if [ -L "$base/current" ]; then
    old_pointer=$(readlink "$base/current"); valid_pointer "$old_pointer" || err 'Unknown release link'
    [ "$old_assets" = "$base/current" ] || err 'Existing release link is not the active Geo data'
    [ -L "$ui" ] && [ "$(readlink "$ui")" = "$ui_target" ] || err 'Platform catalogue link was changed'
    [ "$action" != install ] || err 'Already installed'
elif [ "$action" != install ] && [ "$action" != check ]; then err 'Initialize with install first'
elif [ -e "$base/current" ]; then err 'Unexpected current directory'; fi
if [ -z "$old_pointer" ]; then
    [ -f "$ui" ] && [ ! -L "$ui" ] || err 'Platform UI must be installed first'
    cp -p "$ui" "$work/original-ui"
fi
if [ "$action" = update ] && [ -f "$base/paused" ]; then echo 'Updates are paused after a manual rollback; run resume to follow latest again'; exit 0; fi

# Local PassWall2 runtime files describe the SOCKS inbounds. Read only their
# loopback ports, and only after a direct request failed.
proxy_ports() {
    local c
    for c in /tmp/etc/passwall2/nodesocks_default_*.json; do
        [ -f "$c" ] || continue
        ucode -e 'let j=json(require("fs").readfile(ARGV[0])); for(let i in j.inbounds) if((i.protocol=="socks"||i.type=="socks")&&i.listen=="127.0.0.1"){let p=i.port||i.listen_port; if(type(p)=="int"&&p>=1&&p<=65535)printf("%d\n",p);}' "$c" 2>/dev/null || :
    done | sort -nu
}
valid_download() {
    if [ "$2" = manifest ]; then lua "$helper" manifest "$1" > "$work/release.candidate"
    else [ "$(wc -c < "$1")" -eq "$3" ] && [ "$(sha "$1")" = "$2" ]; fi
}
download() {
    local url="$1" file="$2" limit="$3" expected="$4" port
    set -- -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 6 --max-time 150 --max-filesize "$limit" -o "$file.part" "$url"
    if curl -q --noproxy '*' "$@" && valid_download "$file.part" "$expected" "$limit"; then mv "$file.part" "$file"; return; fi
    for port in $(proxy_ports); do
        case "$port" in ''|*[!0-9]*) continue;; esac
        rm -f "$file.part"
        if curl -q --proxy "socks5h://127.0.0.1:$port" --noproxy '' "$@" && valid_download "$file.part" "$expected" "$limit"; then
            echo 'Verified rule download through local PassWall2.' >&2
            mv "$file.part" "$file"; return
        fi
    done
    err 'Unable to download and verify the official rule release over the direct or local PassWall2 route.'
}
if [ "$action" = rollback ] || [ "$action" = rollback-check ]; then
    previous=$(readlink "$base/previous") || err 'No previous subscription release available'
    valid_pointer "$previous" || err 'Invalid previous release'
    cp "$base/$previous/release" "$work/release"
    source_dir="$base/$previous"
else
    download https://api.github.com/repos/Ghostdehole/routing-rules/releases/latest "$work/meta" 1048576 manifest
    mv "$work/release.candidate" "$work/release"
    source_dir=$old_assets
fi
tag=$(head -n 1 "$work/release")
tail -n +2 "$work/release" > "$work/expected"
# The directory name is content-addressed, including the tag and three digests.
new_pointer=releases/$(sha "$work/release")
if [ "$old_pointer" = "$new_pointer" ]; then
    while read -r hash size name; do [ "$(sha "$base/current/$name")" = "$hash" ] || err 'An installed asset was changed outside the updater'; done < "$work/expected"
    if [ "$action" = resume ]; then rm -f "$base/paused"; fi
    echo "Already current: $tag";exit 0
fi
while read -r hash size name; do
    if [ -f "$source_dir/$name" ] && [ "$(sha "$source_dir/$name")" = "$hash" ]; then cp "$source_dir/$name" "$work/files/$name"
    elif [ "$action" = rollback ] || [ "$action" = rollback-check ]; then err "Stored previous release failed checksum: $name"
    else download "https://github.com/Ghostdehole/routing-rules/releases/download/$tag/$name" "$work/files/$name" "$size" "$hash"; fi
    [ "$(wc -c < "$work/files/$name")" -eq "$size" ] && [ "$(sha "$work/files/$name")" = "$hash" ] || err "Broken release asset: $name"
done < "$work/expected"
ads=absent
if [ -f "$work/files/ads.srs" ]; then ads=present
elif [ "$action" != rollback ] && [ "$action" != rollback-check ] && [ -n "$old_pointer" ] && [ -s "$old_assets/ads.srs" ]; then err 'Latest release is missing its advertised ad database'
fi
lua "$helper" catalog "$work/files"
ucode -e 'let fs=require("fs"),rows=[];for(let f in ["policy.json","catalog.json"])for(let r in json(fs.readfile(ARGV[0]+"/"+f)))if(!r.locked&&!r.private)push(rows,r);print(sprintf("%J",rows));' "$work/files" > "$work/files/catalog-v1.json"
ucode -e 'let rows=json(require("fs").readfile(ARGV[0]));if(length(rows)<900 || type(rows[0].ips)!="array")exit(1);' "$work/files/catalog-v1.json"
# Tests for every in-use tag follow the catalogue and size sanity checks.
# Country tags can legitimately appear or disappear between database vendors.
for kind in geosite geoip; do
    nice -n 10 geoview -lowmem=true -type "$kind" -input "$work/files/$kind.dat" > "$work/raw"
    awk '/^[A-Za-z0-9@_!.-]+$/ { print tolower($0) }' "$work/raw" | sort -u > "$work/$kind-new"
    if [ "$kind" = geosite ]; then minimum=1200; important='cn google github youtube steam chaoxing geolocation-!cn'; else minimum=210; important='cn us private telegram'; fi
    [ "$(wc -l < "$work/$kind-new")" -ge "$minimum" ] || err "Unexpected $kind database size"
    for label in $important; do grep -Fqx -- "$label" "$work/$kind-new" || err "Missing critical $kind group $label"; done
    if cmp -s "$old_assets/$kind.dat" "$work/files/$kind.dat"; then : > "$work/$kind.unchanged"; fi
done
for file in cn-supplement education-direct; do
    sing-box rule-set decompile --output "$work/$file.json" "$work/files/$file.srs"
    ucode -e 'let j=json(require("fs").readfile(ARGV[0])); if(!length(j.rules))exit(1);' "$work/$file.json"
done
if [ "$ads" = present ]; then
    sing-box rule-set decompile --output "$work/ads.json" "$work/files/ads.srs"
    ucode -e 'let j=json(require("fs").readfile(ARGV[0])),count=0;for(let r in j.rules){for(let k in keys(r))if(k!="domain"&&k!="domain_suffix"&&k!="ip_cidr")exit(1);count+=length(r.domain||[])+length(r.domain_suffix||[])+length(r.ip_cidr||[]);}if(!count)exit(1);' "$work/ads.json"
fi
cp -p "$pkg" "$work/cfg/passwall2";cp -p "$pkg" "$work/old/passwall2"
if [ -z "$old_pointer" ]; then
    lua "$helper" config "$work/cfg" "$work/delta" "$work/files"
    lua "$helper" sync "$work/cfg" "$work/delta" "$ui" "$work/files" ui
else
    lua "$helper" sync "$work/cfg" "$work/delta" "$old_assets" "$work/files"
fi
lua "$helper" ads "$work/cfg" "$work/delta" "$ads" "$work/files"
lua "$helper" references "$work/cfg" "$work/delta" > "$work/references"
for f in "$cache"/*.srs; do
    [ -f "$f" ] || continue
    name=${f##*/}; case "$name" in geosite-*.srs) kind=geosite;; geoip-*.srs) kind=geoip;; *) err 'Unrecognized cache file';; esac
    label=${name#*-}; label=${label%.srs}
    case "$label" in ''|*[!A-Za-z0-9.@_!-]*) err 'Invalid cache label';; esac
    if ! grep -Fqx -- "${label%@*}" "$work/$kind-new"; then
        if grep -Fqx -- "$kind-$label" "$work/references"; then err "Release removed needed $kind group $label"; fi
        continue
    fi
    if [ -f "$work/$kind.unchanged" ]; then cp "$f" "$work/cache/$name"; else
        nice -n 10 geoview -type "$kind" -action convert -input "$work/files/$kind.dat" -list "$label" -output "$work/cache/$name" -lowmem=true >/dev/null
    fi
    [ "$(head -c 3 "$work/cache/$name")" = SRS ] || err "Unable to regenerate $name"
done
semantic "$work/cfg" > "$work/new.sha"
lua "$helper" selections "$work/old" "$work/cfg" "$work/delta"
test "$config_hash" = "$(sha "$pkg")" && pending || err 'PassWall2 changed during verification'
if [ "$action" = check ] || [ "$action" = rollback-check ]; then echo "Verified $tag, $(wc -l < "$work/expected") assets, active groups, platform catalogue, refreshed cache and UCI preview"; exit 0; fi
if [ ! -d "$base/releases" ]; then mkdir -p "$base/releases"; fi
newdir="$base/$new_pointer"
if [ ! -d "$newdir" ]; then
    disk_stage=$(mktemp -d "$base/releases/.tmp-XXXXXXXX")
    while read -r hash size name; do
        if [ -n "$old_pointer" ] && cmp -s "$work/files/$name" "$old_assets/$name" && ln "$old_assets/$name" "$disk_stage/$name" 2>/dev/null; then :; else cp "$work/files/$name" "$disk_stage/$name"; fi
        test "$(sha "$disk_stage/$name")" = "$hash"; chmod 644 "$disk_stage/$name"
    done < "$work/expected"
    cp "$work/files/catalog-v1.json" "$disk_stage/catalog-v1.json";chmod 644 "$disk_stage/catalog-v1.json"
    cp "$work/release" "$disk_stage/release";chmod 644 "$disk_stage/release";chmod 755 "$base" "$base/releases" "$disk_stage";mv "$disk_stage" "$newdir";disk_stage=
else
    while read -r hash size name; do test "$(sha "$newdir/$name")" = "$hash"; done < "$work/expected"
    cmp -s "$newdir/catalog-v1.json" "$work/files/catalog-v1.json" || err 'Derived platform catalogue does not match'
fi
test "$config_hash" = "$(sha "$pkg")" && pending || err 'New user edits before activation; leaving current version active'
phase=1;switch_link "$new_pointer" "$base/current"
if [ -z "$old_pointer" ]; then
    test "$(sha "$ui")" = "$(sha "$work/original-ui")" || err 'Platform UI changed during preparation'
    tmp_ui="$ui.new-${work##*.}";test ! -e "$tmp_ui" && test ! -L "$tmp_ui"
    ln -s "$ui_target" "$tmp_ui";lua "$helper" swap "$tmp_ui" "$ui"
fi
if [ "$had_cache" = 1 ]; then
    mv "$cache" "$work/old-cache";phase=2
else
    test ! -e "$cache" && test ! -L "$cache" || err 'A concurrent client created the rule cache'
    mkdir -p "${cache%/*}";phase=2
fi
mv "$work/cache" "$cache"
if ! cmp -s "$work/cfg/passwall2" "$pkg"; then
    test "$config_hash" = "$(sha "$pkg")" && pending || err 'New user edits before UCI write; cancelling'
    phase=3
    copy_atomic "$work/cfg/passwall2" "$pkg"
fi
/etc/init.d/passwall2 restart 8>&- > "$work/start.log" 2>&1
ready=0
for i in $(seq 1 100); do
    if [ -s "$active" ] && pidof sing-box >/dev/null && lua "$helper" test "$active" 2>/dev/null && sing-box check -c "$active" > "$work/check.log" 2>&1; then ready=1;break; fi
    sleep 2
done
[ "$ready" = 1 ] || err 'New PassWall2 runtime failed verification'
lua "$helper" selections "$work/old" /etc/config "$work/delta"
curl -fsS --noproxy '*' --max-time 10 "http://127.0.0.1:8080/luci-static/resources/pw2-platform/catalog-v1.json?version=$tag" -o "$work/ui-http"
cmp -s "$work/ui-http" "$newdir/catalog-v1.json" || err 'LuCI cannot serve the new platform catalogue'
if [ -n "$old_pointer" ]; then switch_link "$old_pointer" "$base/previous"; fi
if [ "$action" = rollback ]; then : > "$base/paused"; elif [ "$action" = resume ]; then rm -f "$base/paused"; fi
phase=0
# Keep current and previous. Remove only release directories this script owns.
for dir in "$base"/releases/*; do
    [ -d "$dir" ] && [ ! -L "$dir" ] && [ -f "$dir/release" ] || continue
    name=${dir##*/}; [ "${#name}" = 64 ] && [ "$(sha "$dir/release")" = "$name" ] || continue
    [ "$dir" = "$newdir" ] || [ "$dir" = "$base/$old_pointer" ] || rm -rf "$dir"
done
echo "Installed $tag; sing-box loaded the education and China rules and refreshed rule cache."
