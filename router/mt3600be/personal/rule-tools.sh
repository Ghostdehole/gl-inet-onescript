#!/bin/sh
# Independent MT3600BE integration. No hooks, bind mounts, overlays or patches
# in the PassWall2 package. Unknown vendor builds must be reviewed separately.
set -eu
umask 077
src=$(CDPATH='' cd -- "$(dirname "$0")" && pwd -P)
pkg=$src/rules
bin=/usr/libexec/routing-rules
v=$bin/engine
root=/etc/mt3600be-routing
store=/usr/share/routing-rules
cfg=/etc/config/passwall2
web=/www/luci-static/resources
cron=/etc/crontabs/root
line="0 * * * * $bin/check-scheduled.sh daily"
once="0 14 * * * $bin/check-scheduled.sh daily"
old_line="47 10,22 * * * $bin/check-scheduled.sh"
gen=/usr/lib/lua/luci/passwall2/util_sing-box.lua
dns=/usr/share/passwall2/helper_dnsmasq.lua
stock=9420540bd390652905b19e684a7a0250848b51522737e297b72901db3a506dea
helper=ff50c64057d331f20b91fe6ef427f26a1a1f473ded6c66740da81dfe03e444eb
action=${1:-stage}
fail(){ echo "$*" >&2;exit 1; }
sha(){ sha256sum "$1"|cut -d' ' -f1; }
regular(){ [ -f "$1" ] && [ ! -L "$1" ]; }
match(){ regular "$1" && [ "$(sha "$1")" = "$2" ]; }
put(){
    local t
    test ! -L "$2" || return 1
    if [ -e "$2" ];then regular "$2" || return 1;fi
    t=$(mktemp "${2%/*}/.mt-stage.XXXXXXXX") || return 1
    cp -p "$1" "$t" && { [ "$3" = keep ] || chmod "$3" "$t"; } && mv -f "$t" "$2" || { rm -f "$t";return 1; }
}
test "$(cat /tmp/sysinfo/board_name)" = glinet,gl-mt3600be
test "$(cat /etc/version.build)" = 1204
for f in "$bin" "$v" "$root" "$cron" "$cfg" "$web/view/mt3600be-routing" "$web/view/pw2-platform" "$web/pw2-platform" "$root/files" "$root/options.json" /tmp/mt3600be-routing /tmp/mt3600be-rule-tools.lock /tmp/routing-rules-update.lock;do
    [ ! -L "$f" ] || fail "Unexpected symlink $f"
done
exec 7>/tmp/mt3600be-rule-tools.lock;flock -n 7 || fail 'Installer busy'
for mark in /usr/bin/.mt3600be-sing-box /tmp/mt3600be-core-hold;do
    test ! -e "$mark" && test ! -L "$mark" || fail '仍有未完成的核心切换，请先核查恢复状态。'
done
case "$action" in
subscribe)
    cmp -s "$pkg/update-release.sh" "$bin/update-release.sh"
    "$v/schedule.sh" check
    if [ -L "$store/current" ];then method=update;else method=install;fi
    "$bin/update-release.sh" "$method" 7>&-
    "$v/schedule.sh" enable
    exit ;;
stage|if-supported|check|detach|remove) ;;
*) exit 2 ;;
esac
skip(){
    if [ "$action" = if-supported ];then echo "保留现有配置，未接管分流增强。$*" >&2;exit 0;fi
    fail "$*"
}
regular "$cfg" && regular "$gen" && regular "$dns" || skip '未找到受支持的 PassWall2 文件。'
app=$(uci -q get 'passwall2.@global_app[0].sing_box_file' || :)
moving=0
case "$app" in
    ''|/usr/bin/sing-box|"$v/launch.sh") ;;
    "$bin/v2/launch.sh")
        case "$action" in check|stage|if-supported) ;; *) fail '请先安装当前适配器再解除接管。';;esac
        moving=1
        prior_ui=$web/pw2-platform/catalog-v1.json
        . "$pkg/migrate-layout.sh"
        test ! -L /tmp/routing-rules-update-v2.lock
        exec 6>/tmp/routing-rules-update-v2.lock
        flock -n 6 || fail 'Previous updater is running'
        ;;
    *) skip '保留自定义 sing-box 路径。';;
esac
case "$action" in remove|detach) [ -f "$root/files" ] || exit 0 ;;
*)
    match "$gen" "$stock" || skip '生成器版本变化，保留原文件，需重新核验。'
    match "$dns" "$helper" || skip 'DNS 助手版本变化，保留原文件，需重新核验。'
    match /usr/share/passwall2/app.sh 39d439a69ef46f84b38cf881584c668adb90fca467cbae0700f5f539a0b27a8d &&
        match /usr/share/passwall2/utils.sh e5b80f77413ec0bba513998b1ba28bba318b4657dfadc732143ecdd5a73912d2 || skip '启动流程版本变化，需重新核验。'
    case "$(/usr/bin/sing-box version | head -1)" in 'sing-box version 1.14.7'|'sing-box version 1.14.9'|'sing-box version 1.14.11') ;;
        *) skip '当前内核未经验证。' ;;
    esac
    /bin/sh -c 'exec -a /tmp/etc/passwall2/bin/sing-box /usr/bin/sing-box version' >/dev/null || skip 'Shell 不支持保留守护进程名称。'
    ;;
esac
exec 8>/tmp/routing-rules-update.lock;flock -n 8 || fail 'Rule update in progress'
[ ! -e "$store/.pending" ] && [ ! -L "$store/.pending" ] ||
    fail '上次切换尚未确认，请先运行 sh /usr/libexec/routing-rules/update-release.sh recover 并确认恢复。'
[ ! -e /tmp/rr2-mt3600be-gate ] && [ ! -L /tmp/rr2-mt3600be-gate ] ||
    fail '临时转发保护尚未解除，请先核对分流服务及恢复状态。'
sh "$pkg/engine/state.sh" quiet || fail '请先处理 PassWall2 待应用的配置。'
work=$(mktemp -d /tmp/mt-install.XXXXXXXX)
gated=0;started=0;restart=0;reload=0;init_changed=0;entry_swap=0;detaching=0
entry_on(){
    local rc=0
    sh "$pkg/engine/entry-guard.sh" on || rc=$?
    case "$rc" in
        0) return 0 ;;
        75) echo '当前环境不支持只读挂载，仅启用开机入口校验。' >&2;return 0 ;;
        *) return 1 ;;
    esac
}
rpc_was_up=0
if pidof rpcd >/dev/null 2>&1;then rpc_was_up=1;fi
before=$(sha "$cfg")
: >"$work/plan"; : >"$work/files"; : >"$work/undo"
refresh(){
    local file
    for file in /tmp/luci-indexcache /tmp/luci-indexcache.*;do
        if regular "$file";then rm -f "$file" || return 1;fi
    done
    if [ "$rpc_was_up" = 1 ] || pidof rpcd >/dev/null 2>&1;then
        rpc_was_up=1
        /etc/init.d/rpcd reload 7>&- 8>&- || return 1
    fi
}
rpc_ready(){
    local expected i
    [ "$rpc_was_up" = 1 ] || return 0
    expected=$(sed -n "s/.*{version='\([0-9][0-9.]*\)',revision=.*/\1/p" "$pkg/engine/rpc.lua")
    [ -n "$expected" ] || return 1
    for i in $(seq 1 12);do
        if pidof rpcd >/dev/null 2>&1 && ubus -t 6 call mt3600be.routing status 2>/dev/null |
            EXPECTED="$expected" lua -e '
                local r=require("luci.jsonc").parse(io.read("*a"))
                if type(r)~="table" or r.version~=os.getenv("EXPECTED") or
                    type(r.revision)~="string" or #r.revision~=24 or not r.revision:match("^%x+$") or
                    r.intact~=true or r.attached~=true or r.pending~=false or r.recoveryPending~=false then os.exit(1) end
            ' 2>/dev/null;then return 0;fi
        sleep 1
    done
    return 1
}
release_gate(){
    if [ "$gated" = 1 ];then
        sh "$pkg/engine/gate.sh" off || sh "$pkg/engine/gate.sh" off || return 1
        gated=0
    fi
}
finish(){
    rc=$?
    trap - EXIT INT HUP TERM
    set +e
    saved=0
    if [ "$started" = 1 ] && [ "$rc" != 0 ];then
        if [ "$entry_swap" = 1 ];then sh "$pkg/engine/entry-guard.sh" off || saved=1;fi
        if [ "$moving" = 1 ];then layout_undo || saved=1;fi
        if [ "$init_changed" = 1 ];then /etc/init.d/mt3600be-routing disable || saved=1;fi
        while read -r dst bak expected mode;do
            if [ -f "$dst" ] && [ "$(sha "$dst")" != "$expected" ];then
                if [ -f "$bak" ] && cmp -s "$bak" "$dst";then continue;fi
                echo "Concurrent change at $dst, not overwritten" >&2;saved=1;continue
            fi
            if [ "$bak" = - ];then rm -f "$dst" || saved=1
            else put "$bak" "$dst" "$mode" || saved=1;fi
        done <"$work/undo"
        if [ "$entry_swap" = 1 ] && [ "$app" = "$v/launch.sh" ] && [ -x "$v/entry-guard.sh" ];then
            entry_on || saved=1
        fi
        if [ "$init_changed" = 2 ];then /etc/init.d/mt3600be-routing enable || saved=1;fi
        if [ "$reload" = 1 ];then refresh || saved=1;fi
        if [ "$restart" = 1 ];then
            if [ "$moving" = 1 ];then v=$bin/v2;fi
            if [ -x "$v/protect.sh" ];then "$v/protect.sh" sync || saved=1;fi
            timeout 175 /etc/init.d/passwall2 restart 7>&- 8>&- >"$work/recover" 2>&1 || saved=1
            running || saved=1
        fi
    fi
    if [ "$saved" = 0 ] && ! release_gate;then
        echo '未能确认临时转发保护已解除，请检查分流状态。' >&2
        rc=1;saved=1
    fi
    if [ "$saved" = 0 ];then
        if [ "$started" = 1 ] && [ "$rc" != 0 ];then echo '分流组件已恢复到安装前状态。' >&2;fi
        rm -rf "$work"
    else
        if [ "$gated" = 1 ];then echo '分流恢复未确认，保留限时转发保护。' >&2;fi
        echo "Recovery needs review. Protected copy in $work" >&2
    fi
    if [ "$moving" = 1 ];then flock -u 6;fi
    exit "$rc"
}
trap finish EXIT
trap 'exit 1' HUP TERM INT
running(){
    local i pid
    for i in $(seq 1 18);do
        for pid in $(pidof sing-box 2>/dev/null);do
            if tr '\000' '\n' <"/proc/$pid/cmdline" |grep -Fxq /tmp/etc/passwall2/acl/acl_default.json;then
                if [ ! -s "$store/current/active-slot" ] || [ "${1:-}" = detach ];then return 0;fi
                if "$v/health.sh" >"$work/health" 2>&1;then return 0;fi
            fi
        done
        sleep 2
    done
    return 1
}
plan(){
    local source=$1 dst=$2 mode=$3 initial=- target=-
    case "$dst" in
        /usr/share/passwall2/*|/usr/lib/lua/luci/passwall2/*|/etc/init.d/passwall2|/usr/bin/sing-box|/usr/bin/xray|/usr/bin/geoview)
            fail 'Refusing to write to an upstream component' ;;
    esac
    [ ! -L "$dst" ] || fail "Unsafe path $dst"
    if [ -e "$dst" ];then regular "$dst" || fail "Unexpected type $dst";initial=$(sha "$dst");fi
    if [ "$source" != - ];then regular "$source" || fail "Missing input $source";target=$(sha "$source");fi
    if [ "$target" = "$initial" ];then
        # A correct file without its execute bit is still an unusable entry.
        if [ "$source" = - ] || [ "$dst" != "$v/launch.sh" ] || [ -x "$dst" ];then return;fi
    fi
    printf '%s %s %s %s %s\n' "$source" "$dst" "$mode" "$initial" "$target" >>"$work/plan"
}
asset(){
    local file=$1 dest=$2 perm=$3 digest prior
    digest=$(sha "$file")
    if [ -e "$dest" ] && ! cmp -s "$file" "$dest";then
        regular "$dest" || fail "Unrecognized $dest"
        prior=$(sha "$dest")
        if ! grep -Fxq "$prior $dest" "$root/files" 2>/dev/null && ! grep -Fxq "$prior ${file##*/}" "$src/previous.sha256";then
            # The upstream component updater may replace its configured target with a core.
            [ "$dest" = "$v/launch.sh" ] && [ "$app" = "$dest" ] &&
                regular "$root/files" && grep -q " $v/launch.sh\$" "$root/files" &&
                sh "$pkg/engine/entry-guard.sh" replaced ||
                fail "Unknown file at $dest. No changes made."
        fi
    fi
    if [ "$action" = remove ];then plan - "$dest" "$perm";return;fi
    if [ "$action" != detach ];then
        printf '%s %s\n' "$digest" "$dest" >>"$work/files"
        plan "$file" "$dest" "$perm"
    fi
}
for file in "$pkg/engine/"*.sh "$pkg/engine/"*.lua;do
    name=${file##*/}
    case "$name" in
        rpc.lua) asset "$file" /usr/libexec/rpcd/mt3600be.routing 755 ;;
        init.sh) asset "$file" /etc/init.d/mt3600be-routing 755 ;;
        *.sh) sh -n "$file";asset "$file" "$v/$name" 755 ;;
        *.lua) asset "$file" "$v/$name" 644 ;;
    esac
done
asset "$src/dns/mt3600be_dns.lua" "$v/mt3600be_dns.lua" 644
asset "$src/dns/default-cache.lua" "$v/default-cache.lua" 644
asset "$pkg/luci/menu.json" /usr/share/luci/menu.d/mt3600be-routing.json 644
asset "$pkg/luci/acl.json" /usr/share/rpcd/acl.d/mt3600be-routing.json 644
asset "$pkg/luci/overview.js" "$web/view/mt3600be-routing/overview.js" 644
asset "$pkg/luci/platform-menu.json" /usr/share/luci/menu.d/pw2-platform-catalog.json 644
asset "$pkg/luci/platform-catalog.js" "$web/view/pw2-platform/catalog.js" 644
for name in release-helper.lua update-release.sh check-scheduled.sh;do
    case "$name" in *.sh) perm=755;;*)perm=644;;esac
    asset "$pkg/$name" "$bin/$name" "$perm"
done
data=$web/pw2-platform/services.json
if [ "$moving" = 1 ];then
    layout_check
    if [ ! -L "$store/current" ];then plan "$pkg/luci/empty-catalog.json" "$data" 644;fi
elif [ -L "$data" ];then
    test "$(readlink "$data")" = "$store/current/services.json" || fail 'Unexpected platform link'
elif [ "$action" = remove ];then
    if cmp -s "$pkg/luci/empty-catalog.json" "$data";then plan - "$data" 644;fi
elif [ "$action" != detach ] && [ ! -e "$data" ];then plan "$pkg/luci/empty-catalog.json" "$data" 644;fi
if [ "$action" = remove ] || [ "$action" = detach ];then
    newapp=$(cat "$root/prior-path")
    case "$newapp" in /usr/bin/sing-box|default) ;;*)fail 'Unexpected saved path';;esac
    if [ -f "$root/cron-added" ] && [ -f "$cron" ];then
        awk -v job="$line" -v once="$once" -v prior="$old_line" '$0!=job && $0!=once && $0!=prior' "$cron" >"$work/cron"
        plan "$work/cron" "$cron" 600
        plan - "$root/cron-added" 600
    fi
    # Keep the removal receipt until the installed schedule is gone too.
    if [ "$action" = remove ];then plan - "$root/files" 600;fi
else
    newapp=$v/launch.sh
    if [ ! -f "$root/prior-path" ];then
        [ "$app" != "$newapp" ] || fail 'Adapter state missing'
        printf '%s\n' "${app:-default}" >"$work/prior"
        plan "$work/prior" "$root/prior-path" 600
    fi
    # Stage only the current settings. The service and UI never read a retired switch.
    prior=$root/options.json
    [ -f "$prior" ] || prior=$v/options.json
    [ ! -L "$prior" ] || fail 'Unexpected options link'
    lua - "$pkg/engine/settings.lua" "$prior" <<'LUA' >"$work/options"
local m=dofile(arg[1])
local raw=m.read(arg[2])
local j=require('luci.jsonc')
if not raw then print(j.stringify(m.defaults));return end
assert(#raw<=2048)
local saved=assert(j.parse(raw))
for _,key in ipairs(m.modes) do
    if saved[key]~=nil then
        m.bits(saved)
        io.write(raw) -- Leave a valid file byte-identical on repeat installs.
        return
    end
end
local input=m.defaults
for _,key in ipairs(m.flags) do
    if saved[key]~=nil then input[key]=saved[key] end
end
m.bits(input)
print(j.stringify(input))
LUA
    plan "$work/options" "$root/options.json" 600
    if [ ! -e "$root/legacy-releases" ];then
        : >"$work/legacy"
        for release in "$store/current" "$store/previous";do
            if [ -L "$release" ] && [ ! -e "$release/active-slot" ] && [ ! -e "$release/v2-slot" ];then
                regular "$release/release" && [ "$(readlink "$release")" = "releases/$(sha "$release/release")" ] || fail 'Unexpected legacy pointer'
                head -n1 "$release/release" | grep -Ex 'rules-[0-9]{12}-[0-9a-f]{12}' >>"$work/legacy"
            fi
        done
        plan "$work/legacy" "$root/legacy-releases" 600
    fi
    plan "$work/files" "$root/files" 600
fi
geo=$(uci -q get 'passwall2.@global_rules[0].v2ray_location_asset' || :)
next_geo=$geo
if [ -L "$store/current" ] && [ -s "$store/current/release" ] && ! grep -q ' geosite.dat$' "$store/current/release";then
    case "$geo" in "$store/current/"|"$store/xray/current/") ;; *) fail 'Unknown Geo data directory. No changes made.';;esac
    next_geo="$store/current/"
    if [ "$action" = detach ] || [ "$action" = remove ];then
        # A detached stock generator needs a complete, matching DAT pair.
        # Preparation is explicit and uses the same immutable release.
        key=$(sha "$store/current/release")
        slot=$(cat "$store/current/active-slot")
        case "$slot" in a|b) ;;*)fail 'Unknown native slot';;esac
        next_geo="$store/xray/current/"
        test ! -L "$store/xray" && test ! -L "$store/xray/$key" &&
            test "$(readlink "$store/xray/current")" = "$key" ||
            fail "请先运行 $bin/update-release.sh prepare-xray 准备同版 DAT，原配置已保留。"
        sh "$pkg/engine/pack.sh" list "$store/current/release" "$store/current/slot-$slot" >/dev/null
        meta="$store/current/slot-$slot/router-manifest.json"
        if [ ! -f "$meta" ];then meta="$store/current/slot-$slot/manifest-v2.json";fi
        lua "$pkg/engine/bundle.lua" xray "$meta" "$store/current/release" >"$work/dat-pair"
        while read -r digest bytes name;do
            match "$next_geo$name" "$digest" || fail 'Xray assets changed. No changes made.'
        done <"$work/dat-pair"
    fi
fi
if [ "${app:-default}" != "$newapp" ] || [ "$geo" != "$next_geo" ];then
    mkdir "$work/conf" "$work/delta"
    cp -p "$cfg" "$work/conf/passwall2"
    # -P tells this UCI CLI not to commit. With -t, save only to the
    # private tree and confirm that a new cursor sees the same physical file.
    staged(){ uci -q -c "$work/conf" -t "$work/delta" "$@"; }
    if [ "${app:-default}" != "$newapp" ];then
        if [ "$newapp" = default ];then staged delete 'passwall2.@global_app[0].sing_box_file'
        else staged set "passwall2.@global_app[0].sing_box_file=$newapp";fi
    fi
    if [ "$geo" != "$next_geo" ];then
        staged set "passwall2.@global_rules[0].v2ray_location_asset=$next_geo"
    fi
    staged commit passwall2
    [ ! -s "$work/delta/passwall2" ] || fail 'UCI staging did not commit the file'
    test "$(uci -q -c "$work/conf" get 'passwall2.@global_app[0].sing_box_file' || echo default)" = "$newapp"
    test "$(staged get 'passwall2.@global_app[0].sing_box_file' || echo default)" = "$newapp"
    # Compare all UCI entries, including subscriptions, order, secrets and egress selections.
    test "$(staged get 'passwall2.@global_rules[0].v2ray_location_asset' || :)" = "$next_geo"
    uci -q show passwall2 | grep -Ev '^passwall2\.[^.]*\.(sing_box_file|v2ray_location_asset)=' >"$work/a"
    staged show passwall2 | grep -Ev '^passwall2\.[^.]*\.(sing_box_file|v2ray_location_asset)=' >"$work/b"
    cmp -s "$work/a" "$work/b" || fail 'Unrelated UCI change'
    plan "$work/conf/passwall2" "$cfg" 600
fi
# Even if the JS files are up to date, older installations can serve them
# with LuCI's unchanged APK version. Repair the shared view template first.
# The template has its own checksum, lock, original and standalone uninstaller.
case "$action" in
    stage|if-supported)
        sh "$src/../view-cache-fix/install.sh" install 7>&- 8>&- ||
            skip 'LuCI 页面版本补丁未通过核验，已保留分流配置。' ;;
esac
if [ ! -s "$work/plan" ];then
    case "$action" in
        stage|if-supported)
            "$v/state.sh" integrity && rpc_ready || fail '当前适配程序或 LuCI 接口未通过校验。'
            entry_on || fail '启动入口挂载异常，已保留现场。'
            if [ -s "$store/current/active-slot" ] && [ "$(uci -q get 'passwall2.@global[0].enabled' || :)" = 1 ];then
                running active || fail '当前服务未通过验收，请先核对运行状态。'
            fi;;
    esac
    echo '分流增强已是当前版本，无需重载。';exit 0
fi
if [ "$action" = check ];then echo "Verified $(wc -l <"$work/plan") planned file changes. No activation.";exit 0;fi
# A change confined to the two existing JS views and their checksums cannot
# affect traffic. No daemon or client cache needs to be restarted in this case.
views_only=0
if [ "$action" = stage ] && [ "$app" = "$v/launch.sh" ] && [ -x "$v/state.sh" ] &&
    sh "$pkg/engine/state.sh" integrity &&
    awk -v a="$web/view/mt3600be-routing/overview.js" -v b="$web/view/pw2-platform/catalog.js" -v list="$root/files" '
        NF!=5 || $1=="-" || $4=="-" {exit 1}
        $2==a || $2==b {view=1;next}
        $2==list {digest=1;next}
        {exit 1}
        END {if(!view || !digest)exit 1}' "$work/plan";then
    views_only=1
fi
if [ "$views_only" = 0 ] && [ -s /tmp/etc/passwall2/acl/acl_default.json ] && [ "$(uci -q get 'passwall2.@global[0].enabled' || :)" = 1 ];then
    if [ -s "$store/current/active-slot" ] || [ "$moving" = 1 ];then restart=1;fi
fi
if [ "$restart" = 1 ];then
    sh "$pkg/engine/gate.sh" check
    gated=1
    sh "$pkg/engine/gate.sh" on
fi
test "$(sha "$cfg")" = "$before"
sh "$pkg/engine/state.sh" quiet
started=1
if [ "$moving" = 1 ];then layout_start;fi
if [ "$action" = detach ] || [ "$action" = remove ] || grep -Fq " $v/launch.sh " "$work/plan";then
    sh "$pkg/engine/entry-guard.sh" off || fail '无法确认启动入口的挂载归属，已停止。'
    entry_swap=1
fi
if [ "$action" = remove ] || [ "$action" = detach ];then
    # Persist the validated upstream executable and DAT paths before removing
    # any adapter files, including if power is lost mid-uninstall.
    awk -v c="$cfg" '$2==c' "$work/plan" >"$work/ordered"
    awk -v c="$cfg" '$2!=c' "$work/plan" >>"$work/ordered"
    mv "$work/ordered" "$work/plan"
    detaching=1
else
    mkdir -p -m 755 "$bin" "$v" "$web/view/mt3600be-routing" "$web/view/pw2-platform" "$web/pw2-platform" /usr/share/rpcd/acl.d /usr/libexec/rpcd
    mkdir -p -m 700 "$root"
fi
detach_ready(){
    [ "$detaching" = 1 ] || return 0
    test "$(uci -q get 'passwall2.@global_app[0].sing_box_file' || echo default)" = "$newapp"
    sync
    # Use the verified release, even if a previous removal lost power
    # partway through deleting the installed files.
    sh "$pkg/engine/protect.sh" off
    sh "$pkg/engine/dns-cache.sh" release
    if [ -x /etc/init.d/mt3600be-routing ] && /etc/init.d/mt3600be-routing enabled;then
        /etc/init.d/mt3600be-routing disable;init_changed=2
    fi
    detaching=0
}
n=0
while read -r source dst perm initial target;do
    if [ "$dst" != "$cfg" ];then detach_ready;fi
    if [ "$action" = remove ] && [ "$dst" = "$root/files" ];then sync;fi
    n=$((n+1));bak=-;bits=600
    if [ "$initial" != - ];then
        match "$dst" "$initial" || fail "Concurrent edit $dst"
        bak=$work/before$n;cp -p "$dst" "$bak"
        bits=keep
    else
        test ! -e "$dst" && test ! -L "$dst" || fail "Path appeared $dst"
    fi
    echo "$dst $bak $target $bits" >>"$work/undo"
    if [ "$source" = - ];then rm -f "$dst"
    else
        match "$source" "$target" || fail 'Staged content changed'
        put "$source" "$dst" "$perm"
        match "$dst" "$target"
    fi
done <"$work/plan"
detach_ready
test "$(uci -q get 'passwall2.@global_app[0].sing_box_file' || echo default)" = "$newapp" || fail 'Core path was not persisted'
if [ "$action" != remove ] && [ "$action" != detach ];then
    match "$gen" "$stock" && match "$dns" "$helper" || fail 'Package integrity check failed'
    "$v/state.sh" integrity || fail "Adapter verification failed"
    "$v/launch.sh" version >/dev/null
    entry_on || fail '未能保护启动入口。'
    /usr/libexec/rpcd/mt3600be.routing list | grep -q submit
    if [ "$views_only" = 1 ];then
        started=0
        echo '分流页面已更新，未重载 PassWall2 和 rpcd。'
        exit 0
    fi
    if ! /etc/init.d/mt3600be-routing enabled;then
        init_changed=1
        /etc/init.d/mt3600be-routing enable
    fi
    if pidof rpcd >/dev/null 2>&1;then "$v/protect.sh" sync;fi
fi
if [ "$action" != detach ];then
    reload=1;refresh
    if [ "$action" != remove ];then rpc_ready || fail 'LuCI RPC not available or stale';fi
fi
if [ "$restart" = 1 ];then
    timeout 175 /etc/init.d/passwall2 restart 7>&- 8>&- >"$work/log" 2>&1
    case "$action" in remove|detach) running detach;;*)running active;;esac
fi
if grep -Fq " $cron " "$work/plan";then /etc/init.d/cron reload || /etc/init.d/cron restart;fi
release_gate || fail '不能确认转发保护已解除，正恢复安装前状态。'
started=0
if [ "$moving" = 1 ];then layout_done || echo 'Review retained prior assets.' >&2;fi
if [ "$action" != remove ] && [ "$action" != detach ] && regular "$root/cron-added" &&
    { grep -qxF "$old_line" "$cron" || grep -qxF "$once" "$cron"; };then
    "$v/schedule.sh" enable 7>&- 8>&- || fail '分流已通过验收，原自动计划需检查。'
fi
case "$action" in
remove|detach) echo '已解除启动器接管，保留节点、规则数据与用户偏好。' ;;
*) echo '分流增强已安装。请打开 LuCI → 服务 → 分流增强。' ;;
esac
