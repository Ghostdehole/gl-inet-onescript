#!/bin/sh
# GL-MT3600BE, GL.iNet OpenWrt 25. Use the package manager for all file changes.
set -eu
umask 077

base=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd)
assets="$base/assets"
stock_feeds=/etc/apk/repositories.d/distfeeds.list
store_url=https://istore.istoreos.com/repo-apk
argon_version=3.2.0-r1
upstream_version=3.0.7-r11
work=''
arch_stage=''
keep_arch=0
committing_quickstart=0
die() { printf '%s\n' "$*" >&2; exit 1; }

menu() {
    cat <<'MENU'
GL-MT3600BE · OpenWrt 25
1  all          安装四个界面组件和 PassWall2 + sing-box
2  argon        LuCI 的 Argon 主题、设置与简体中文
3  istore       iStore 软件商店
4  quickstart   LuCI 的 iStoreOS 首页与网络向导（含 iStore 依赖）
5  glinjector   GL 面板个性化助手（原作者登录页与壁纸上传校验）
6  check        只读检查型号、系统、LuCI 和已安装组件
7  passwall2    PassWall2、中文界面、sing-box 和地理规则库
8  interfaces-fix  LuCI 接口页保留原厂蜂窝 IPv6 绑定
9  channel-fix     LuCI 信道分析适配原厂无线接口
10 luci-fixes      只安装适配版 LuCI 页面及资源缓存修复
   firewall-view-fix   防火墙状态页识别原厂 MAC 黑名单规则
   view-cache-fix      更新 LuCI 页面脚本的缓存标识
   quickstart-menu-fix 稳定 QuickStart 首页和整理 Argon 侧栏
   hosts-fix         补齐主机名映射页面
   rule-tools        安装或更新分流增强、平台目录与规则订阅工具
   sing-box-update   检查并升级受管 sing-box，启动验收失败自动恢复
   rules-subscribe   选好并运行 CN 分流节点后，订阅并定时更新公开规则
   dns-fix           兼容入口，安装独立分流增强模块
   uninstall-补丁名    单独卸载相应补丁
0  quit         退出
请先在 GL 原厂管理界面的“系统 → 高级设置”启用 LuCI（单装 GL 面板助手可跳过）。
QuickStart 会启动后台服务，监听网络事件。已有校园网认证时，安装后保留现行 WAN 设置即可。
PassWall2 全新安装后代理保持关闭；已有的节点、开关和 DNS 设置由原配置管理。
软件包可重新加载自己的服务；本安装器不重启路由器。
MENU
}

target() {
    local path model matched=0
    for path in /proc/gl-hw-info/model /tmp/sysinfo/board_name /tmp/sysinfo/model; do
        [ -r "$path" ] || continue
        model=$(tr -d '\r\000' < "$path" | tr '[:upper:]' '[:lower:]')
        case "$model" in
            mt3600be|gl-mt3600be|'gl.inet gl-mt3600be'|'glinet,gl-mt3600be'|'glinet,mt3600be') matched=1 ;;
        esac
    done
    [ "$matched" = 1 ] || die '此安装器仅适配 GL-MT3600BE。'
    [ -s /etc/glversion ] && grep -Eq "^DISTRIB_RELEASE=['\"]?25\." /etc/openwrt_release ||
        die '需要 GL 原厂 OpenWrt 25.x 固件。'
    command -v apk >/dev/null && [ -d /lib/apk ] || die '此固件未提供 APK 包管理器。'
    case "$(apk --print-arch)" in aarch64|aarch64_cortex-a53) ;; *) die 'APK 工具的编译架构不匹配。' ;; esac
    [ "$(sed -n '1p' /etc/apk/arch)" = aarch64_cortex-a53 ] || die 'APK 已配置的首选架构不匹配。'
}

luci_ready() {
    [ -x /www/cgi-bin/luci ] && [ "$(uci -q get uhttpd.main.inited)" = 1 ] &&
        [ "$(uci -q get uhttpd.main.enabled)" = 1 ]
}

status() {
    printf '设备 GL-MT3600BE，GL 固件 %s，APK 主架构 %s\n' "$(cat /etc/glversion)" "$(sed -n '1p' /etc/apk/arch)"
    if luci_ready; then echo 'LuCI 已初始化并启用'; else echo 'LuCI 尚未在 GL 管理界面启用'; fi
    for pkg in luci-theme-argon luci-app-store luci-app-quickstart quickstart glinjector luci-app-passwall2 luci-i18n-passwall2-zh-cn sing-box; do
        if apk info -e "$pkg" >/dev/null 2>&1; then apk list --installed "$pkg"; else printf '%s 尚未安装\n' "$pkg"; fi
    done
    for patch in interfaces-fix channel-fix firewall-view-fix hosts-fix view-cache-fix quickstart-menu-fix; do
        if [ -f "$base/$patch/install.sh" ]; then
            sh "$base/$patch/install.sh" status || :
        fi
    done
    if [ -f /etc/config/passwall2 ]; then
        printf 'PassWall2 总开关=%s，SOCKS=%s，ACL=%s\n' \
            "$(uci -q get 'passwall2.@global[0].enabled' || echo unspecified)" \
            "$(uci -q get 'passwall2.@global[0].socks_enabled' || echo unspecified)" \
            "$(uci -q get 'passwall2.@global[0].acl_enable' || echo unspecified)"
    fi
}

# Copy selected release files before verification. APK never reads a mutable shared upload afterwards.
stage_apk() {
    local file=$1 digest
    [ -f "$assets/$file" ] && [ ! -L "$assets/$file" ] && [ -f "$assets/SHA256SUMS" ] ||
        die "离线包缺少 $file 或 SHA256SUMS，请完整解压同一版本的发行包。"
    digest=$(awk -v file="$file" '$2 == file {n++; hash=$1} END {
        if (n != 1 || length(hash) != 64 || hash ~ /[^0-9a-f]/) exit 1; print hash
    }' "$assets/SHA256SUMS") || die "校验清单缺少唯一有效的 $file 摘要。"
    cp "$assets/$file" "$work/$file"
    (cd "$work" && printf '%s  %s\n' "$digest" "$file" | sha256sum -c -) ||
        die "$file 校验失败。"
}

argon_packages() {
    local pkg
    for pkg in luci-theme-argon luci-app-argon-config luci-i18n-argon-config-zh-cn; do
        printf '%s-%s.apk\n' "$pkg" "$argon_version"
    done
}

check_injector() {
    if apk info -e "glinjector=$upstream_version" >/dev/null 2>&1; then return 0; fi
    if apk info -e glinjector=3.0.7-r10 >/dev/null 2>&1; then
        return 0
    fi
    if apk info -e glinjector >/dev/null 2>&1 && ! apk info -e glinjector=3.0.7-r9 >/dev/null 2>&1; then
        die '已有未验证版本的 GL 个性化助手，已停止以保护现有页面。'
    fi
    [ -f /rom/www/gl_home.html ] && [ -f /www/gl_home.html ] ||
        die '缺少原厂 GL 面板模板。'
}

stock_apk() { apk --repositories-file "$stock_feeds" "$@"; }

# apk 3 checks that every tag in world has a loaded index, even for an offline
# add of an unrelated package. The private empty index satisfies that check
# without allowing the unsigned local install to select any other packages.
prepare_tagged_world() {
    local tags file
    local_repos=/dev/null
    [ -s /etc/apk/world ] || return 0
    tags=$(sed -n 's/^[^@[:space:]]*@\([[:alnum:]_+.-]*\).*/@\1/p' /etc/apk/world | sort -u)
    [ -n "$tags" ] || return 0
    : > "$work/APKINDEX"
    tar -czf "$work/APKINDEX.tar.gz" -C "$work" APKINDEX
    local_repos="$work/local.list"
    printf '%s\n' "$tags" | awk -v idx="$work/APKINDEX.tar.gz" '{print $1, idx}' > "$local_repos"

    # Only tagged entries accompany the vendor feeds for signed transactions.
    cat "$stock_feeds" > "$work/stock-with-tags.list"
    printf '\n' >> "$work/stock-with-tags.list"
    for file in /etc/apk/repositories /etc/apk/repositories.d/*.list; do
        [ -f "$file" ] && [ "$file" != "$stock_feeds" ] || continue
        awk '$1 ~ /^@[[:alnum:]_+.-]+$/ {print}' "$file" >> "$work/stock-with-tags.list"
    done
    stock_feeds="$work/stock-with-tags.list"
}

# No cached or online feed participates in the digest-checked local installation.
local_apk() { apk --no-network --no-cache --repositories-file "$local_repos" --allow-untrusted "$@"; }

install_local() {
    local group=$1 dependencies=$2 pkg missing=''
    shift 2
    if ! local_apk add --simulate "$@" >/dev/null 2>&1; then
        for pkg in $dependencies; do
            if ! apk info -e "$pkg" >/dev/null 2>&1; then missing="$missing $pkg"; fi
        done
        if [ -n "$missing" ]; then
            [ -s "$stock_feeds" ] || die '找不到 GL 固件的 APK 源清单。'
            printf '将从固件签名源安装所缺依赖%s\n' "$missing"
            stock_apk update
            # Package names come exclusively from the fixed per-component list below.
            stock_apk add --simulate $missing && stock_apk add $missing || die "$group 的固件依赖安装失败。"
        fi
        local_apk add --simulate "$@" || die "$group 的离线依赖校验失败。"
    fi
    local_apk add "$@" || die "$group 本地 APK 安装失败。"
}

install_argon() {
    local file name
    set --
    for file in $(argon_packages); do
        name=${file%"-$argon_version.apk"}
        if apk info -e "$name>$argon_version" >/dev/null 2>&1; then die "已有较新的 $name，已停止以免降级。"; fi
        if ! apk info -e "$name=$argon_version" >/dev/null 2>&1; then set -- "$@" "$work/$file"; fi
    done
    if [ "$#" -gt 0 ]; then
        install_local Argon 'ca-bundle coreutils coreutils-timeout flock jsonfilter libc luci-base ucode-mod-math wget-ssl' "$@"
    fi
    for file in $(argon_packages); do
        name=${file%"-$argon_version.apk"}
        apk info -e "$name=$argon_version" >/dev/null || die "$name 安装状态异常。"
    done
    echo 'Argon 及设置已安装。'
}

install_injector() {
    sh "$base/glinjector-upstream/install.sh" install "$work/glinjector-$upstream_version.apk" "$local_repos"
}

# The upstream public key matches istoreos/istore commit a97ace34, blob 81070b0d.
prepare_store_keys() {
    local key
    mkdir -p "$work/keys" "$work/cache"
    [ -s "$stock_feeds" ] || die '找不到 GL 固件的 APK 源清单。'
    for key in /etc/apk/keys/*.pem /etc/apk/keys/*.pub; do [ ! -f "$key" ] || cp "$key" "$work/keys/"; done
    cat > "$work/keys/istore.pem" <<'PEM'
-----BEGIN PUBLIC KEY-----
MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEybK5eaXsrK06Thc1dbA3FC45Tlp8
8X5Z831vU6JggiV6tJiwI/B05IsdklTaZE8SYh0XCHcnXSjzRMLtarBisg==
-----END PUBLIC KEY-----
PEM
    (cd "$work/keys" && printf '%s  istore.pem\n' '17d39c124a39a0f0bf54601073ddb3d42bad45b40be9ad28c17e805bee04db08' | sha256sum -c -) ||
        die 'iStore 公钥校验失败。'
}

signed_apk() {
    local mode=$1
    shift
    if [ "$mode" = quickstart ]; then
        # iStore moved QuickStart to its LinkEase feeds. Keep NAS dependencies
        # and use the same pinned key and repositories for all three steps.
        set -- --repository "$store_url/all/nas_luci/packages.adb" \
            --repository "$store_url/aarch64_generic/nas/packages.adb" \
            --repository "$store_url/all/linkease-noarch/packages.adb" \
            --repository "$store_url/aarch64_generic/linkease-bin/packages.adb" "$@"
    fi
    apk --cache-dir "$work/cache" --keys-dir "$work/keys" --repositories-file "$stock_feeds" \
        --repository "$store_url/all/store/packages.adb" "$@"
}

enable_quickstart_arch() {
    # apk 3.0.5 add ignores --arch when operating on the system root, including --root /.
    # iStore's archlist for Cortex-A53 explicitly lists aarch64_generic for userspace packages.
    grep -Fxq aarch64_generic /etc/apk/arch && return 0
    [ -f /etc/apk/arch ] && [ ! -L /etc/apk/arch ] || die '无法安全更新 APK 架构清单。'
    arch_stage=$(mktemp -d /etc/apk/.gl-mt3600be-arch.XXXXXXXX)
    cp -p /etc/apk/arch "$arch_stage/original"
    cp -p "$arch_stage/original" "$arch_stage/expected"
    if [ -n "$(tail -c 1 "$arch_stage/original")" ]; then printf '\n' >> "$arch_stage/expected"; fi
    printf 'aarch64_generic\n' >> "$arch_stage/expected"
    cp -p "$arch_stage/expected" "$arch_stage/new"
    cmp -s /etc/apk/arch "$arch_stage/original" || die 'APK 架构设置已被其他进程更改，请重试。'
    mv "$arch_stage/new" /etc/apk/arch
    echo '已向现有 APK 架构列表追加 aarch64_generic，供 QuickStart 及其后续更新使用。'
}

install_store_packages() {
    local group=$1
    shift
    if ! apk info -e "$@" >/dev/null 2>&1; then
        prepare_store_keys
        signed_apk "$group" update || die "$group 签名索引更新失败。"
        if [ "$group" = quickstart ]; then enable_quickstart_arch; fi
        signed_apk "$group" add --simulate "$@" || die "$group 的签名或依赖检查失败。"
        if [ "$group" = quickstart ]; then committing_quickstart=1; fi
        signed_apk "$group" add "$@" || die "$group 安装失败。"
        if [ "$group" = quickstart ]; then keep_arch=1; fi
    fi
    apk info -e "$@" >/dev/null || die "$group 安装状态异常。"
    printf '%s 已安装。\n' "$group"
}

install_quickstart() {
    install_store_packages quickstart luci-app-store luci-app-quickstart luci-i18n-quickstart-zh-cn quickstart
    sh "$base/quickstart-fix/install.sh" install
    install_supported_view quickstart-menu-fix
}

passwall_apk() {
    LC_ALL=C apk --timeout 30 --keys-dir "$work/pw-keys" --repositories-file "$work/pw-repos.list" "$@"
}

# Retry only the index fetch. Keep the same signed repositories and never
# replay a solve or an add, which may already have changed the package database.
update_passwall_indexes() {
    local log="$work/pw-update.log"
    if passwall_apk update > "$log" 2>&1; then
        cat "$log"
        return
    fi
    cat "$log" >&2 || return 1
    LC_ALL=C awk -v base="$1" '
        function feed(name, url, line) {
            url=base "/" name "/packages.adb"
            line=" [" url "]"
            official[line]=1
            warning["WARNING: updating and opening " url ": unexpected end of file"]=line
        }
        function reject() {bad=1; exit}
        BEGIN {feed("passwall_packages"); feed("passwall2")}
        complete {reject()}
        pending {
            if (!($0 in warning) || seen[warning[$0]]++) reject()
            pending=0; failed++; next
        }
        !listing && /^ERROR: wget: exited with error [48]$/ {pending=1; next}
        ($0 in official) || ($0 ~ /^ \[https:\/\/fw[.]gl-inet[.]com\/releases\/v25[.]x\/v25[.]12[.][0-9]+\/[a-zA-Z0-9_.+\/-]+\/packages[.]adb\]$/ && !index($0,"..")) {
            if (seen[$0]++) reject()
            listing=1; next
        }
        /^[12] unavailable, 0 stale; [1-9][0-9]* distinct packages available$/ && $1==failed {complete=1; next}
        {reject()}
        END {exit (bad || !complete)}
    ' "$log" || return 1
    echo 'PassWall 签名索引下载中断，5 秒后从原地址重试一次。' >&2
    sleep 5 || return 1
    passwall_apk update
}

check_feed_file() {
    if [ -e "$2" ] || [ -L "$2" ]; then
        [ -f "$2" ] && [ ! -L "$2" ] && cmp -s "$1" "$2" ||
            die "$2 已存在不同内容，请核对后重试。"
    fi
}

# Publish fully written files on the same filesystem. A different pre-existing
# or concurrently created key/feed belongs to its administrator.
add_feed_file() {
    local source=$1 target=$2 tmp
    if [ ! -e "$target" ] && [ ! -L "$target" ]; then
        tmp=$(mktemp "${target%/*}/.mt3600be-pw.XXXXXXXX")
        if ! cat "$source" > "$tmp" || ! chmod 644 "$tmp"; then
            rm -f "$tmp"; die "无法准备 $target。"
        fi
        ln "$tmp" "$target" 2>/dev/null || :
        rm -f "$tmp"
    fi
    [ -f "$target" ] || die "无法创建 $target。"
    check_feed_file "$source" "$target"
}

install_passwall() {
    local key=/etc/apk/keys/passwall.pub feed=/etc/apk/repositories.d/passwall2.list
    local url pk fresh=0 enabled opt core_pending=/etc/apk/.mt3600be-new-sing-box
    if [ -e "$core_pending" ] || [ -L "$core_pending" ]; then
        [ -d "$core_pending" ] && [ ! -L "$core_pending" ] || die 'sing-box 安装状态路径异常。'
    fi
    mkdir -p "$work/pw-keys"
    # Official openwrt-passwall-build/files/apk.pub, verified in the tested release.
    cat > "$work/pw-keys/passwall.pub" <<'PEM'
-----BEGIN PUBLIC KEY-----
MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEOmXHYLJGWFQCtbWqDqlxMvcAvkZZ
Owy7UzzBIOxrGSAiu1blMeX96Q55Q9PH5GyjPwYiT4nrrwRgIttggGK62w==
-----END PUBLIC KEY-----
PEM
    (cd "$work/pw-keys" && printf '%s  passwall.pub\n' '52802b143489214e13b78f96599a147a638205cc22d9dd6d71229504e38ddc00' | sha256sum -c -) ||
        die 'PassWall 公钥摘要不符。'
    url=https://master.dl.sourceforge.net/project/openwrt-passwall-build/releases/packages-25.12/aarch64_cortex-a53
    printf '@passwall %s/passwall_packages/packages.adb\n@passwall %s/passwall2/packages.adb\n' "$url" "$url" > "$work/pw-feed.list"
    check_feed_file "$work/pw-keys/passwall.pub" "$key"
    check_feed_file "$work/pw-feed.list" "$feed"
    . "$base/personal/pinned-packages.sh"
    if [ -f "$key" ] && [ -f "$feed" ] &&
        apk info -e luci-app-passwall2 luci-i18n-passwall2-zh-cn geoview sing-box v2ray-geoip v2ray-geosite >/dev/null 2>&1; then
        install_pinned_payload "$core_pending"
        return 0
    fi
    if [ ! -e /etc/config/passwall2 ] && ! apk info -e luci-app-passwall2 >/dev/null 2>&1; then fresh=1; fi
    for pk in /etc/apk/keys/*; do
        [ -f "$pk" ] && [ "$pk" != "$key" ] || continue
        cp "$pk" "$work/pw-keys/"
    done
    cat "$stock_feeds" > "$work/pw-repos.list"
    printf '\n' >> "$work/pw-repos.list"
    cat "$work/pw-feed.list" >> "$work/pw-repos.list"
    update_passwall_indexes "$url" || die 'PassWall2 或所需 GL 签名索引更新失败。'
    set -- coreutils coreutils-base64 coreutils-nohup coreutils-timeout curl ip-full libc libuci-lua lua luci-compat luci-lib-jsonc luci-lua-runtime lyaml resolveip unzip tcping@passwall sing-box@passwall v2ray-geoip@passwall v2ray-geosite@passwall
    passwall_apk add --simulate "$@" > "$work/pw-plan" || die 'PassWall2 依赖求解失败。'
    cat "$work/pw-plan"
    # Package versions in the upstream feed change over time. Allow installation
    # of missing dependencies, never remove/replace installed firmware packages
    # or obtain a kernel/module from the third-party repository.
    awk '/^\([[:space:]]*[0-9]+\/[0-9]+\)/ &&
        ($0 !~ /\) Installing / || $0 ~ /\) Installing (kernel|kmod-[^ ]+)@passwall /) {exit 1}' "$work/pw-plan" ||
        die '预演需要变更已有软件，或从第三方源安装内核模块，已停止。'
    add_feed_file "$work/pw-keys/passwall.pub" "$key"
    add_feed_file "$work/pw-feed.list" "$feed"
    # APK can commit the dependency before a process exit or reboot. Keep its
    # initial ownership across retries until the bundled payload is complete.
    if [ ! -e /usr/bin/sing-box ] && [ ! -L /usr/bin/sing-box ] && [ ! -d "$core_pending" ]; then
        mkdir "$core_pending" || die '无法记录 sing-box 首次安装状态。'
    fi
    passwall_apk add "$@" || die 'PassWall2 安装未完成，签名源已保留供重试。'
    install_pinned_payload "$core_pending"
    apk info -e luci-app-passwall2 luci-i18n-passwall2-zh-cn sing-box v2ray-geoip v2ray-geosite >/dev/null ||
        die 'PassWall2 组件安装状态异常。'
    if [ "$fresh" = 1 ] && [ -f /etc/config/passwall2 ]; then
        enabled=0
        for opt in enabled socks_enabled acl_enable localhost_proxy; do
            if [ "$(uci -q get "passwall2.@global[0].$opt")" = 1 ]; then
                uci set "passwall2.@global[0].$opt=0"; enabled=1
            fi
        done
        if [ "$enabled" = 1 ]; then uci commit passwall2; /etc/init.d/passwall2 stop; fi
    fi
    echo 'PassWall2、中文界面和 sing-box 已安装。'
}

install_supported_view() {
    local rc
    if sh "$base/$1/install.sh" install; then return 0; else rc=$?; fi
    [ "$rc" = 3 ] || return "$rc"
    printf '%s：当前页面版本不在适配范围，已跳过。\n' "$1"
}

[ "$#" -le 1 ] || die '用法见 sh install.sh --help'
action=${1:-menu}
if [ "$action" = menu ]; then
    menu
    [ -t 0 ] || exit 0
    printf '请选择，直接回车退出：'
    IFS= read -r action || exit 0
fi
case "$action" in
    glinjector-upstream) action=glinjector ;;
    0|q|Q|quit|'') exit 0 ;;
    -h|--help) menu; exit 0 ;;
    1) action=all ;; 2) action=argon ;; 3) action=istore ;; 4) action=quickstart ;;
    5) action=glinjector ;; 6) action=check ;; 7) action=passwall2 ;;
    8) action=interfaces-fix ;; 9) action=channel-fix ;; 10) action=luci-fixes ;;
    all|argon|istore|quickstart|glinjector|passwall2|check|luci-fixes|interfaces-fix|channel-fix|firewall-view-fix|view-cache-fix|quickstart-menu-fix|hosts-fix|rule-tools|routing-enhance|rules-subscribe|sing-box-update|dns-fix|uninstall-hosts-fix|uninstall-rule-tools|uninstall-dns-fix) ;;
    uninstall-interfaces-fix|uninstall-channel-fix|uninstall-firewall-view-fix|uninstall-view-cache-fix|uninstall-quickstart-menu-fix) ;;
    *) die '未知选项，可用 --help 查看菜单。' ;;
esac
target
command -v uci >/dev/null || die '缺少固件工具 uci。'
if [ "$action" = check ]; then status; exit 0; fi
case "$action" in
    all|passwall2)
        for mark in /usr/share/routing-rules/.pending /tmp/rr2-mt3600be-gate /usr/bin/.mt3600be-sing-box /tmp/mt3600be-core-hold;do
            [ ! -e "$mark" ] && [ ! -L "$mark" ] ||
                die '分流切换或恢复尚未确认，暂不改动软件包。请先核对分流增强状态。'
        done ;;
esac
case "$action" in
    rule-tools|routing-enhance) exec sh "$base/personal/rule-tools.sh" stage ;;
    sing-box-update) exec sh "$base/personal/core-update.sh" ;;
    rules-subscribe) sh "$base/personal/rule-tools.sh" stage; exec sh "$base/personal/rule-tools.sh" subscribe ;;
    uninstall-rule-tools) exec sh "$base/personal/rule-tools.sh" remove ;;
    dns-fix) exec sh "$base/personal/dns-kit.sh" install ;;
    uninstall-dns-fix) exec sh "$base/personal/dns-kit.sh" remove ;;
    luci-fixes)
        for patch in interfaces-fix channel-fix firewall-view-fix hosts-fix view-cache-fix; do
            sh "$base/$patch/install.sh" install
        done
        if [ -f /usr/lib/lua/luci/controller/quickstart.lua ]; then
            install_supported_view quickstart-menu-fix
        fi
        exit 0 ;;
    interfaces-fix|channel-fix|firewall-view-fix|hosts-fix)
        sh "$base/$action/install.sh" install
        exec sh "$base/view-cache-fix/install.sh" install ;;
    view-cache-fix|quickstart-menu-fix) exec sh "$base/$action/install.sh" install ;;
    uninstall-*) exec sh "$base/${action#uninstall-}/install.sh" uninstall ;;
esac
case "$action" in
    all|passwall2) grep -Eq "^DISTRIB_RELEASE=['\"]?25\.12([.'\"-]|$)" /etc/openwrt_release ||
        die '本版 PassWall2 签名源仅适配 OpenWrt 25.12。';;
esac
case "$action" in
    all|quickstart) [ -f "$base/quickstart-fix/install.sh" ] && [ -f "$base/quickstart-fix/curl" ] &&
        [ -f "$base/quickstart-menu-fix/install.sh" ] && [ -f "$base/quickstart-menu-fix/sidebar.js" ] ||
        die '缺少 QuickStart 补丁文件，请完整解压同一版本的发行包。';;
esac
[ "$(id -u)" = 0 ] || die '请在路由器的 root 终端安装。'
pending=$(uci changes) || die '无法检查待提交的 UCI 设置。'
[ -z "$pending" ] || die '当前有待提交的 UCI 设置，请先保存或撤销对应的管理页改动，再安装组件。'
case "$action" in all|quickstart) echo 'QuickStart 将安装网络向导并启动监听网络事件的服务。';; esac
if [ "$action" != glinjector ]; then
    luci_ready || die '请先通过 GL 原厂管理页“系统 → 高级设置”安装并打开 LuCI，再重新运行。'
fi
case "$action" in
    all|glinjector) check_injector ;;
esac
work=$(mktemp -d /tmp/gl-mt3600be.XXXXXXXX) || die '无法创建临时目录。'
cleanup() {
    if [ -n "$arch_stage" ]; then
        if [ "$committing_quickstart" = 1 ] && { [ ! -r /lib/apk/db/installed ] || grep -Fxq 'A:aarch64_generic' /lib/apk/db/installed; }; then
            keep_arch=1
        fi
        # Restore only our exact file if the solve failed. Respect concurrent edits,
        # and retain a required architecture if APK already installed a generic package.
        if [ "$keep_arch" = 0 ] && [ -f "$arch_stage/expected" ] && [ -f "$arch_stage/original" ] &&
            cmp -s /etc/apk/arch "$arch_stage/expected"; then
            mv "$arch_stage/original" /etc/apk/arch
            echo '已恢复安装前的 APK 架构清单。' >&2
        fi
        rm -f "$arch_stage/original" "$arch_stage/expected" "$arch_stage/new"
        rmdir "$arch_stage"
    fi
    case "$work" in /tmp/gl-mt3600be.????????) rm -rf -- "$work" ;; esac
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
exec 9</lib/apk
flock -n 9 || die '另一个安装器正在运行。请稍后重试。'
prepare_tagged_world
case "$action" in all|argon) for file in $(argon_packages); do stage_apk "$file"; done ;; esac
case "$action" in
    all|glinjector) stage_apk "glinjector-$upstream_version.apk" ;;
esac
case "$action" in
    all)
        echo '完整安装将配置 Argon、iStore、QuickStart、GL 面板助手、PassWall2 和 sing-box。'
        install_injector
        install_argon
        install_store_packages istore luci-app-store
        install_quickstart
        install_passwall
        for patch in interfaces-fix channel-fix firewall-view-fix hosts-fix view-cache-fix; do
            install_supported_view "$patch"
        done
        if [ "$(cat /etc/version.build)" = 1204 ]; then
            sh "$base/personal/rule-tools.sh" if-supported
        fi ;;
    argon)
        install_argon
        if [ -f /usr/libexec/mt3600be-quickstart-menu/install.sh ] && [ -f /usr/lib/lua/luci/controller/quickstart.lua ]; then
            install_supported_view quickstart-menu-fix
        fi ;;
    istore) install_store_packages istore luci-app-store ;;
    quickstart) install_quickstart ;;
    glinjector) install_injector ;;
    passwall2) install_passwall ;;
esac
