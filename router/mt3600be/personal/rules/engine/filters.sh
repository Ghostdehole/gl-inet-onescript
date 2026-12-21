# Sourced by pack.sh; reuse its strict HTTPS, direct-then-local-SOCKS transport.
# The caller holds the update/apply lock. All downloads and checks run in RAM.
profile=${mode%%-*}
if [ -n "${4:-}" ];then
    read_pins "$4"
elif [ -e "$pack/pins" ] || [ -L "$pack/pins" ];then
    read_pins "$pack/pins"
fi
case "$profile" in filters|phishing) ;; *) exit 2;;esac
mode=filters-${mode#*-}
filter_plan() {
    if [ -n "${pinned_ext:-}" ];then valid "$1" "$ext_digest" || return 1;fi
    lua "$here/filters.lua" filter-plan "$1" "$pack/index.json" "$stage/body" "$profile" >"$stage/plan" || return 1
    edition=$(head -n1 "$stage/plan") || return 1
    [ -z "${pinned_ext:-}" ] || [ "$edition" = "$pinned_ext" ] || return 1
    [ "$(sha "$stage/body"|cut -c1-16)" = "${edition##*-}" ] || return 1
    tail -n+2 "$stage/plan" >"$stage/parts"
}
filter_valid(){
    valid "$1" "$digest" && [ "$(wc -c <"$1")" -eq "$bytes" ] && [ "$(head -c 3 "$1")" = SRS ]
}
filter_check(){
    local part digest bytes f
    [ -d "$1" ] && [ ! -L "$1" ] && [ ! -L "$1/index.json" ] && [ ! -L "$1/feed.json" ] &&
        cmp -s "$1/feed.json" "$pack/index.json" && filter_plan "$1/index.json" || return 1
    while read -r digest bytes part;do filter_valid "$1/$part" || return 1;done <"$stage/parts"
    for f in "$1"/* "$1"/.[!.]* "$1"/..?*;do
        [ -e "$f" ] || [ -L "$f" ] || continue
        case "${f##*/}" in index.json|feed.json) ;; *)
            awk -v n="${f##*/}" '$3==n{ok=1}END{exit !ok}' "$stage/parts" || return 1;;
        esac
    done
}
filter_store=/usr/share/routing-rules/$profile
test ! -L "$filter_store"
if [ "$mode" = filters-retire ];then
    # Only prune the exact, complete, verified sidecar for a retired feed.
    retired=$pack
    [ -f "$retired/feed.json" ] && [ ! -L "$retired/feed.json" ]
    name=$(lua "$here/filters.lua" filter-key "$retired/feed.json")
    [ "$retired" = "$filter_store/$name" ] || fail 'unknown filter directory'
    raw_id=${name#feeds-}
    tag=rules-${raw_id#v1-}
    tag=${tag%-*}
    pack="$stage"
    cp "$retired/feed.json" "$pack/index.json"
    index_ok "$pack/index.json" && filter_check "$retired" || fail 'retained unrecognized filter files'
    for ref in /usr/share/routing-rules/current/slot-?/index.json /usr/share/routing-rules/previous/slot-?/index.json;do
        [ -e "$ref" ] || continue
        used=$(lua "$here/filters.lua" filter-key "$ref")
        [ "$name" != "$used" ] || exit 0
    done
    if grep -qF "$name" /tmp/etc/passwall2/acl/acl_*.json 2>/dev/null;then exit 0;fi
    while read -r digest bytes part;do rm -f "$retired/$part";done <"$stage/parts"
    rm -f "$retired/feed.json" "$retired/index.json"
    rmdir "$retired"
    exit 0
fi
if [ -n "${pinned_ext:-}" ];then
    sealed_index "$pack/index.json" || fail 'filter receipt for another installed version'
else
    index_ok "$pack/index.json" || fail 'wrong filter target'
fi
target="$filter_store/$feed"
test ! -L "$target"
if [ -d "$target" ];then
    filter_check "$target" || fail 'modified filter sidecar'
    echo "$target"
    exit 0
fi
case "$mode" in
    filters-local) echo 'absent';exit 0 ;;
    filters-check|filters-prepare) ;;
    *) exit 2 ;;
esac
test ! -e "$target" && [ "$(df -k /tmp|awk 'END{print $4}')" -gt 65536 ]
payload="$stage/sidecar"
mkdir "$payload"
cp "$pack/index.json" "$payload/feed.json"
raw=https://raw.githubusercontent.com/Ghostdehole/routing-rules
if [ -n "${pinned_ext:-}" ];then
    # The release already pins this index. No second moving-branch request.
    download "$raw/$pinned_ext/index.json" "$payload/index.json" 1048576 filter_plan
else
    # Legacy four-file slots have no receipt. They can only use the moving
    # branch while it still agrees with their installed feed and fixed tag.
    download "$raw/extensions/index.json" "$payload/index.json" 1048576 filter_plan
    pin=$(sha "$payload/index.json")
    pin_ok(){ valid "$1" "$pin"; }
    download "$raw/$edition/index.json" "$stage/tagged" 1048576 pin_ok
fi
while read -r digest bytes part;do
    download "$raw/$edition/sing-box/$part" "$payload/$part" "$bytes" filter_valid
done <"$stage/parts"
filter_check "$payload" || fail 'unverified filter shard'
lua - "$stage/parts" "$payload" <<'LUA' >"$stage/parse.json"
local sets={}
for line in io.lines(arg[1]) do
    local id=assert(line:match(' ([%w%-]+%.srs)$'))
    sets[#sets+1]={type='local',format='binary',tag=id,path=arg[2]..'/'..id}
end
print(require('luci.jsonc').stringify({route={rule_set=sets}}))
LUA
/usr/bin/sing-box check -c "$stage/parse.json" >/dev/null || fail 'sing-box rejected filter data'
if [ "$mode" = filters-check ];then exit 0;fi
[ -d "$filter_store" ] || mkdir "$filter_store"
test "$(df -k "$filter_store" |awk 'END{print $4}')" -gt 32768 || fail 'keep Flash headroom'
copy=$(mktemp -d "$filter_store/.part.XXXXXXXX")
claim="$filter_store/.pending-$feed"
cleanup_filter(){
    case "$copy" in "$filter_store"/.part.????????) [ ! -d "$copy" ] || rm -rf "$copy";;esac
    case "$stage" in /tmp/routing-rules-cache/.stage.????????) rm -rf "$stage";;esac
}
trap cleanup_filter EXIT
# Only claim a directory that this locked invocation is about to create.
# A later shard or activation may still fail. Flush the ownership record
# before copying so the next locked recovery can also reclaim a lost job.
test ! -e "$claim" && test ! -L "$claim"
(cd "$payload" && sha256sum feed.json index.json *.srs) >"$stage/hashes"
{
    printf 'rr-sidecar-v1 %s %s\n' "$feed" "${copy##*/}"
    # Normalize checksum tools which explicitly mark binary input with '*'.
    awk 'NF!=2{exit 1} {sub(/^[*]/,"",$2);print $1,$2}' "$stage/hashes"
} >"$stage/claim"
cp "$stage/claim" "$claim"
cmp -s "$stage/claim" "$claim"
sync
cp "$payload/"* "$copy/"
filter_check "$copy" || fail 'filter copy rejected'
test ! -e "$target" && test ! -L "$target"
mv "$copy" "$target"
echo "$target"
