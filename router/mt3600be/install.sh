#!/bin/sh
# GL-MT3600BE, GL.iNet OpenWrt 25. Use the package manager for all file changes.
set -eu
umask 077

base=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd)
assets="$base/assets"
stock_feeds=/etc/apk/repositories.d/distfeeds.list
store_url=https://istore.istoreos.com/repo-apk
argon_version=3.2.0-r1
injector_version=3.0.7-r9
work=''
arch_stage=''
keep_arch=0
committing_quickstart=0
die() { printf '%s\n' "$*" >&2; exit 1; }

menu() {
    cat <<'MENU'
GL-MT3600BE · OpenWrt 25
1  all          安装以下四项，按顺序执行，已有组件可重复检查
2  argon        LuCI 的 Argon 主题、设置与简体中文
3  istore       iStore 软件商店
4  quickstart   LuCI 的 iStoreOS 首页与网络向导（含 iStore 依赖）
5  glinjector   原厂 GL 面板的个性化助手
6  check        只读检查型号、系统、LuCI 和已安装组件
0  quit         退出
请先在 GL 原厂管理界面的“系统 → 高级设置”启用 LuCI（单装 GL 面板助手可跳过）。
QuickStart 会启动后台服务，监听网络事件。已有校园网认证时，安装后保留现行 WAN 设置即可。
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
    for pkg in luci-theme-argon luci-app-store luci-app-quickstart glinjector; do
        if apk info -e "$pkg" >/dev/null 2>&1; then apk list --installed "$pkg"; else printf '%s 尚未安装\n' "$pkg"; fi
    done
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
    if apk info -e glinjector >/dev/null 2>&1 && ! apk info -e "glinjector=$injector_version" >/dev/null 2>&1; then
        die '已有其他版本的 GL 个性化助手。为保护定制页面，本安装器仅支持干净安装或相同版本重试。'
    fi
    [ -f /rom/www/gl_home.html ] && [ -f /www/gl_home.html ] ||
        die '缺少原厂 GL 面板模板。'
}

stock_apk() { apk --repositories-file "$stock_feeds" "$@"; }

# --allow-untrusted is limited to the files from the checked release. No cached or online feed participates.
local_apk() { apk --no-network --no-cache --repositories-file /dev/null --allow-untrusted "$@"; }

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
    if ! apk info -e "glinjector=$injector_version" >/dev/null 2>&1; then
        install_local GlInjector 'libc libuci-lua luci-lib-nixio lua-cjson' "$work/glinjector-$injector_version.apk"
    fi
    apk info -e "glinjector=$injector_version" >/dev/null || die 'GL 个性化助手安装状态异常。'
    echo 'GL 个性化助手已安装，可在 GL 面板中选择并应用外观。'
}

# The upstream public key matches istoreos/istore commit a97ace34, blob 81070b0d.
prepare_store_keys() {
    local key
    mkdir -p "$work/keys" "$work/cache"
    [ -s "$stock_feeds" ] || die '找不到 GL 固件的 APK 源清单。'
    for key in /etc/apk/keys/*.pem; do [ ! -f "$key" ] || cp "$key" "$work/keys/"; done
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
        set -- --repository "$store_url/all/nas_luci/packages.adb" \
            --repository "$store_url/aarch64_generic/nas/packages.adb" "$@"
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

[ "$#" -le 1 ] || die '用法：sh install.sh [all|argon|istore|quickstart|glinjector|check]'
action=${1:-menu}
if [ "$action" = menu ]; then
    menu
    [ -t 0 ] || exit 0
    printf '请选择，直接回车退出：'
    IFS= read -r action || exit 0
fi
case "$action" in
    0|q|Q|quit|'') exit 0 ;;
    -h|--help) menu; exit 0 ;;
    1) action=all ;; 2) action=argon ;; 3) action=istore ;; 4) action=quickstart ;;
    5) action=glinjector ;; 6) action=check ;;
    all|argon|istore|quickstart|glinjector|check) ;;
    *) die '未知选项，可用 --help 查看菜单。' ;;
esac
target
command -v uci >/dev/null || die '缺少固件工具 uci。'
if [ "$action" = check ]; then status; exit 0; fi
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
case "$action" in all|argon) for file in $(argon_packages); do stage_apk "$file"; done ;; esac
case "$action" in all|glinjector) stage_apk "glinjector-$injector_version.apk" ;; esac
case "$action" in
    all)
        echo '完整安装将配置 Argon、签名 iStore 与 QuickStart，并安装 GL 面板助手。失败后可修复原因并重试。'
        install_argon
        install_store_packages istore luci-app-store
        install_store_packages quickstart luci-app-store luci-app-quickstart luci-i18n-quickstart-zh-cn quickstart
        install_injector ;;
    argon) install_argon ;;
    istore) install_store_packages istore luci-app-store ;;
    quickstart) install_store_packages quickstart luci-app-store luci-app-quickstart luci-i18n-quickstart-zh-cn quickstart ;;
    glinjector) install_injector ;;
esac
