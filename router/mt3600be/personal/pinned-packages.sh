#!/bin/sh
# Source from the installer after its private, offline APK index is prepared.
is_dependency_core() {
    local path=$1 entry digest
    entry=$(apk manifest sing-box | awk '$2 == "usr/bin/sing-box" || $2 == "/usr/bin/sing-box" {n++; digest=tolower($1)}
        END {if (n != 1) exit 1; print digest}') || die '无法从 APK 记录核对 sing-box，请检查已安装的软件包。'
    case "$entry" in
        sha256:*|sha256-160:*)
            digest=$(sha256sum "$path") || die '无法读取现有 sing-box。'
            digest=${digest%% *}
            if [ "${entry%%:*}" = sha256-160 ]; then digest=$(printf '%.40s' "$digest"); fi ;;
        sha1:*)
            digest=$(sha1sum "$path") || die '无法读取现有 sing-box。'
            digest=${digest%% *} ;;
        *) die '无法识别已安装 sing-box 的 APK 校验记录。' ;;
    esac
    [ "$digest" = "${entry#*:}" ]
}

install_pinned_payload() {
    local pkg="$base/personal/packages" name ver output path opt current tmp pending=$1 stock_feeds=/etc/apk/repositories.d/distfeeds.list
    (cd "$pkg" && sha256sum -c SHA256SUMS) || die '代理组件发行文件校验失败。'
    set --
    for name in geoview luci-app-passwall2 luci-i18n-passwall2-zh-cn; do
        case "$name" in geoview) ver=0.2.9-r1;; luci-app-passwall2) ver=26.12.1-r1;; *) ver=26.12.1;; esac
        if apk info -e "$name>$ver" >/dev/null 2>&1; then
            echo "$name 已安装较新版本，保留。"
        elif ! apk info -e "$name=$ver" >/dev/null 2>&1; then set -- "$@" "$pkg/$name-$ver.apk"; fi
    done
    if [ "$#" -gt 0 ]; then
        # The dependency transaction authenticated its remote feeds. This
        # second transaction can see only the digest-checked local packages.
        prepare_tagged_world
        local_apk add --simulate "$@" > "$work/pinned-plan" || die '固定版本安装预演失败。'
        if ! awk '/^\([[:space:]]*[0-9]+\/[0-9]+\)/ && $0 !~ /\) (Installing|Upgrading) (geoview|luci-app-passwall2|luci-i18n-passwall2-zh-cn)(@[^ ]+)? / {exit 1}' "$work/pinned-plan"; then
            cat "$work/pinned-plan";die '固定版本预演涉及其他已安装软件。'
        fi
        local_apk add "$@"
    fi
    for name in xray sing-box; do
        case "$name" in xray) opt=xray_file;ver=26.11.9;; *) opt=sing_box_file;ver=1.14.11;; esac
        path=$(uci -q get "passwall2.@global_app[0].$opt" || :)
        if [ "$name" = sing-box ] && { [ "$path" = /usr/libexec/routing-rules/engine/launch.sh ] || [ "$path" = /usr/libexec/routing-rules/v2/launch.sh ]; } &&
            [ -f /etc/mt3600be-routing/files ] && [ ! -L /etc/mt3600be-routing/files ] &&
            [ -f "$path" ] && [ -x "$path" ] && [ ! -L "$path" ] &&
            grep -Fxq "$(sha256sum "$path" |cut -d" " -f1) $path" /etc/mt3600be-routing/files; then
            # The installed launcher may reject a newer core until its adapter is updated.
            path=/usr/bin/sing-box
            [ -f "$path" ] && [ -x "$path" ] && [ ! -L "$path" ] ||
                die "分流增强使用的 $path 缺失或路径异常，请先恢复原有核心。"
            if ! cmp -s "$path" "$pkg/$name"; then
                echo "已保留分流增强使用的 $path。如需单独升级核心，请先执行 sh install.sh routing-enhance，再执行 sh install.sh sing-box-update。"
            fi
            continue
        fi
        if [ -n "$path" ] && [ "$path" != "/usr/bin/$name" ]; then
            [ -f "$path" ] && [ -x "$path" ] || die "$name 的自定义路径 $path 缺少可执行文件。请恢复核心，或在 PassWall2 中改回 /usr/bin/$name 后重试。"
            echo "保留 $name 自定义路径 $path"; continue
        fi
        path=/usr/bin/$name
        test ! -L "$path" || die "现有 $name 是符号链接，请核对后安装。"
        if [ "$name" = sing-box ] && [ -d "$pending" ] && [ -x "$path" ]; then
            if cmp -s "$path" "$pkg/$name"; then continue; fi
            # A manually replaced executable after interruption belongs to the owner.
            if ! is_dependency_core "$path"; then echo '保留安装中断后自行替换的 sing-box。'; continue; fi
        elif [ -x "$path" ]; then
            output=$("$path" version 2>/dev/null) || die "无法识别 $name。"
            case "$name" in xray) current=$(printf '%s\n' "$output" | awk 'NR==1{print $2}');;
                *) current=$(printf '%s\n' "$output" | awk 'NR==1{print $3}');; esac
            [ -n "$current" ] || die "无法识别 $name 版本。"
            if [ "$current" = "$ver" ]; then continue; fi
            if [ "$(apk version -t "$current" "$ver")" != '<' ]; then echo "保留较新版 $name $current";continue; fi
        elif [ -e "$path" ]; then die "$name 的现有文件不可执行。"; fi
        tmp=$(mktemp "/usr/bin/.$name.XXXXXXXX")
        cp "$pkg/$name" "$tmp" && chmod 755 "$tmp" && "$tmp" version >/dev/null && mv -f "$tmp" "$path" ||
            { rm -f "$tmp";die "$name 安装失败。"; }
    done
    if [ -d "$pending" ]; then rmdir "$pending" || die '无法完成 sing-box 安装状态清理。'; fi
}
