#!/bin/sh
# Source from the installer after its private, offline APK index is prepared.
install_pinned_payload() {
    local pkg="$base/personal/packages" name ver output path opt current tmp new_sing_box=${1:-0} stock_feeds=/etc/apk/repositories.d/distfeeds.list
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
        case "$name" in xray) opt=xray_file;ver=26.11.9;; *) opt=sing_box_file;ver=1.14.7;; esac
        path=$(uci -q get "passwall2.@global_app[0].$opt" || :)
        if [ -n "$path" ] && [ "$path" != "/usr/bin/$name" ]; then echo "保留 $name 自定义路径 $path";continue; fi
        path=/usr/bin/$name
        test ! -L "$path" || die "现有 $name 是符号链接，请核对后安装。"
        if [ -x "$path" ]; then
            output=$("$path" version 2>/dev/null) || die "无法识别 $name。"
            case "$name" in xray) current=$(printf '%s\n' "$output" | awk 'NR==1{print $2}');;
                *) current=$(printf '%s\n' "$output" | awk 'NR==1{print $3}');; esac
            [ -n "$current" ] || die "无法识别 $name 版本。"
            if [ "$current" = "$ver" ]; then
                # A fresh dependency install may provide its own build of the same version.
                # Preserve pre-existing administrator binaries, including local same-version builds.
                if [ "$name" != sing-box ] || [ "$new_sing_box" != 1 ] || cmp -s "$path" "$pkg/$name"; then continue; fi
            elif [ "$(apk version -t "$current" "$ver")" != '<' ]; then echo "保留较新版 $name $current";continue; fi
        elif [ -e "$path" ]; then die "$name 的现有文件不可执行。"; fi
        tmp=$(mktemp "/usr/bin/.$name.XXXXXXXX")
        cp "$pkg/$name" "$tmp" && chmod 755 "$tmp" && "$tmp" version >/dev/null && mv -f "$tmp" "$path" ||
            { rm -f "$tmp";die "$name 安装失败。"; }
    done
}
