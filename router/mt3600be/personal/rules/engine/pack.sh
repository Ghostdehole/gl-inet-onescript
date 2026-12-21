#!/bin/sh
# Cache-only, verified immutable feeds. No subscriptions or proxy URLs are read from network payloads.
set -eu
umask 077
here=$(CDPATH='' cd -- "$(dirname "$0")" && pwd -P)
mode=${1:?}; release=${2:?}; pack=${3:?}
[ -s "$release" ] && [ ! -L "$release" ]
tag=$(head -n1 "$release")
base=/tmp/routing-rules-cache
[ ! -L "$base" ]
[ -d "$base" ] || mkdir "$base" || { [ -d "$base" ] && [ ! -L "$base" ]; }
chmod 700 "$base"
stage=$(mktemp -d "$base/.stage.XXXXXXXX")
trap 'case "$stage" in /tmp/routing-rules-cache/.stage.????????) rm -rf -- "$stage";; esac' EXIT
trap 'exit 1' INT HUP TERM
fail() { echo "Native: $*" >&2; exit 1; }
sha() { sha256sum "$1" | cut -d' ' -f1; }
valid() { [ ! -L "$1" ] && [ -s "$1" ] && [ "$(sha "$1")" = "$2" ]; }
lua_bundle() { lua "$here/bundle.lua" "$@"; }
meta_name=router-manifest.json
pack_name=router.tar.gz
if [ "$mode" != fetch ] && [ -f "$pack/manifest-v2.json" ]; then
    meta_name=manifest-v2.json
    pack_name=router-v2.tar.gz
fi
index_ok() {
    lua_bundle index "$1" "$tag" "$mode" > "$stage/index" 2>/dev/null || return 1
    read -r feed client_hash data_hash < "$stage/index" || return 1
    [ "$(printf '%s%s' "$client_hash" "$data_hash" | sha256sum | cut -c1-16)" = "${feed##*-}" ]
}
sums_ok() {
    valid "$1" "$data_hash" && lua_bundle sums "$1" "$meta_name" > "$stage/sums" &&
        read -r manifest_hash archive_hash < "$stage/sums" || return 1
    [ "$mode" != fetch ] ||
        { [ "$manifest_hash" = "$sealed_manifest" ] && [ "$archive_hash" = "$sealed_archive" ]; }
}
meta_ok() {
    valid "$1" "$manifest_hash" && lua_bundle manifest "$1" "$release" > "$stage/manifest" &&
        read -r archive size layout < "$stage/manifest" && [ "$archive_hash" = "$archive" ]
}
file_ok() { valid "$1" "$archive" && [ "$(wc -c < "$1")" -eq "$size" ]; }
read_pins() {
    local value
    [ -f "$1" ] && [ ! -L "$1" ] && [ "$(wc -l < "$1")" -eq 1 ] &&
        [ "$(wc -c < "$1")" -le 512 ] &&
        read -r pinned_feed feed_digest pinned_ext ext_digest sums_digest sealed_manifest sealed_archive <"$1" ||
        fail 'missing publication pins'
    case "$pinned_feed:$pinned_ext" in
        "feeds-${tag#rules-}-"????????????????":extensions-${tag#rules-}-"????????????????) ;;
        *) fail 'wrong publication tags';;
    esac
    case "${pinned_feed##*-}${pinned_ext##*-}" in *[!a-f0-9]*) fail 'invalid publication tag';; esac
    for value in "$feed_digest" "$ext_digest" "$sums_digest" "$sealed_manifest" "$sealed_archive"; do
        [ "${#value}" = 64 ] || fail 'invalid publication digest length'
        case "$value" in *[!a-f0-9]*) fail 'invalid publication digest';; esac
    done
}
sealed_index() {
    valid "$1" "$feed_digest" && index_ok "$1" &&
        [ "$feed" = "$pinned_feed" ] && [ "$data_hash" = "$sums_digest" ]
}
ports() {
    local f
    for f in /tmp/etc/passwall2/nodesocks_default_*.json; do
        [ -s "$f" ] && [ ! -L "$f" ] || continue
        lua - "$f" <<'LUA' 2>/dev/null || :
local t=require('luci.jsonc').parse(assert(io.open(arg[1])):read('*a'))
for _,i in ipairs(t.inbounds or {}) do
    local p=i.port or i.listen_port
    if (i.protocol=='socks' or i.type=='socks') and i.listen=='127.0.0.1' and type(p)=='number'
        and p>=1024 and p<=65535 and p==math.floor(p) then print(p) end
end
LUA
    done | sort -nu
}
# Called only by download. A bad hash cannot trigger extra attempts or a move.
transfer() {
    local rc
    rm -f "$stage/dl" || return 1
    if curl -q "$@" -fsSL --proto '=https' --proto-redir '=https' \
        --connect-timeout "$connect" --max-time "$t" --max-filesize "$max" \
        --speed-limit 1024 --speed-time 25 -o "$stage/dl" "$url" 2>/dev/null; then
        "$verify" "$stage/dl" && return 0
    else
        rc=$?
        case "$rc" in
            5|6|7|16|18|28|35|52|55|56|92|95|97) transient=1 ;;
        esac
        echo "Native: curl $rc for ${path##*/}" >&2
    fi
    return 1
}
# Only this invocation's verified sidecar downloads share the hint. No state
# survives the batch, and a successful direct transfer restores normal budgets.
shard_rescues=0
download() {
    local url="$1" path="$2" max="$3" verify="$4" t port delay transient connect=8
    local budget=33 direct_error shard=0
    if [ "$max" -gt 1048576 ]; then budget=165; fi
    case "$verify:$url" in
        filter_valid:https://raw.githubusercontent.com/Ghostdehole/routing-rules/extensions-*/sing-box/*.srs) shard=1 ;;
    esac
    # One intermittent socket failure should not discard already verified shards.
    # Always try the local proxy before sleeping. Keep the same pinned URL and verifier.
    for delay in 0 2 5; do
        t=$budget
        if [ "$delay" != 0 ]; then
            echo "Native: retry ${path##*/} in ${delay}s" >&2
            sleep "$delay" || return 1
            connect=18
        elif [ "$shard" = 1 ] && [ "$shard_rescues" -ge 2 ]; then
            # Keep direct first. Shorten only its first attempt after two
            # transient failures recovered by a verified loopback proxy.
            connect=2; t=6
        fi
        transient=0
        if transfer --noproxy '*'; then
            shard_rescues=0
            echo "Native: direct OK ${path##*/}" >&2
            mv "$stage/dl" "$path"; return
        fi
        direct_error=$transient
        t=$budget
        if [ "$delay" = 0 ]; then connect=8; fi
        for port in $(ports); do
            case "$port" in ''|*[!0-9]*) continue;; esac
            if transfer --proxy "socks5h://127.0.0.1:$port" --noproxy ''; then
                if [ "$shard" = 1 ] && [ "$direct_error" = 1 ]; then
                    shard_rescues=$((shard_rescues+1))
                else
                    shard_rescues=0
                fi
                echo "Native: local proxy OK ${path##*/}" >&2
                mv "$stage/dl" "$path"; return
            fi
        done
        [ "$transient" = 1 ] || break
    done
    fail "no verified copy of ${path##*/}, keeping installed release"
}
[ ! -L "$pack" ]
case "$mode" in
filters-prepare|filters-check|filters-local|filters-retire|phishing-prepare|phishing-check|phishing-local|phishing-retire)
    . "$here/filters.sh"
    exit 0 ;;
fetch)
    case "$pack" in /tmp/*) ;; *) fail 'fetch to RAM only';; esac
    read_pins "${5:?}"
    mkdir "$pack"
    download "https://raw.githubusercontent.com/Ghostdehole/routing-rules/$pinned_feed/index.json" "$pack/index.json" 524288 sealed_index
    url=https://github.com/Ghostdehole/routing-rules/releases/download/$tag
    download "$url/feed-SHA256SUMS" "$pack/SHA256SUMS" 524288 sums_ok
    download "$url/$meta_name" "$pack/$meta_name" 1048576 meta_ok
    previous=${4:-}
    if [ -n "$previous" ] && file_ok "$previous/$pack_name"; then
        cp "$previous/$pack_name" "$pack/$pack_name"
    else
        download "$url/$pack_name" "$pack/$pack_name" "$size" file_ok
    fi
    ;;
verify|cache|list)
    [ -d "$pack" ] && [ -f "$pack/index.json" ] && [ ! -L "$pack/index.json" ]
    index_ok "$pack/index.json" && sums_ok "$pack/SHA256SUMS" && meta_ok "$pack/$meta_name" &&
        file_ok "$pack/$pack_name" || fail 'corrupt local extension'
    # Four-file slots from earlier installers still boot offline. When pins
    # exist they must describe this exact index, manifest and native archive.
    if [ -e "$pack/pins" ] || [ -L "$pack/pins" ]; then
        read_pins "$pack/pins"
        sealed_index "$pack/index.json" && [ "$manifest_hash" = "$sealed_manifest" ] &&
            [ "$archive_hash" = "$sealed_archive" ] || fail 'mismatched slot receipt'
    fi
    for a in "$pack"/* "$pack"/.[!.]* "$pack"/..?*; do
        [ -e "$a" ] || [ -L "$a" ] || continue
        case "${a##*/}" in index.json|"$meta_name"|"$pack_name"|SHA256SUMS|pins) ;; *) fail 'unexpected file';; esac
    done
    if [ "$mode" = list ]; then printf '%s\n' "$archive"; exit 0; fi
    ;;
*) fail 'invalid command';;
esac
cache=$base/$archive
[ ! -L "$cache" ]
exec 7>"$base/.prepare.lock"
flock -w 45 7 || fail 'cache is busy'
if [ ! -d "$cache" ]; then
    [ "$(df -k /tmp | awk 'END{print $4}')" -gt 98304 ] || fail 'insufficient RAM'
    mkdir "$stage/data"
    mkdir "$stage/data/objects"
    # Every member path is generated from a validated digest. Never extract arbitrary tar paths.
    gzip -dc "$pack/$pack_name" | head -c 25165825 > "$stage/body.tar"
    [ "$(wc -c < "$stage/body.tar")" -le 25165824 ]
    lua_bundle unpack "$pack/$meta_name" "$release" "$stage/body.tar" "$stage/data"
    valid "$stage/data/layout.json" "$layout"
    (cd "$stage/data" && sha256sum -c verified.sha >/dev/null)
    mv "$stage/data" "$cache"
else
    valid "$cache/layout.json" "$layout"
    # Regenerate the checksum list from the authenticated layout instead of trusting an old cache index.
    lua_bundle checkcache "$pack/$meta_name" "$release" "$cache" > "$stage/expected"
    (cd "$cache" && sha256sum -c "$stage/expected" >/dev/null) || fail 'cache checksum'
fi
printf '%s\n' "$cache"
