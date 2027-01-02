#!/usr/bin/env bash
# Run only on a disposable ARM64 Linux CI runner. No host devices or live router are used.
set -euo pipefail
[[ $(uname -m) == aarch64 && $(id -u) == 0 && ${GITHUB_ACTIONS:-} == true ]]
component=$(cd "$(dirname "$0")/.." && pwd)
stage=$(mktemp -d)
firmware=mt3600be-4.11.0_beta2-1204-1113-1794568402.bin
sha=f7fe329a7d0fb786caa320c7714fdf3fb3215ac83501dbfa55283ea91aa02890
downloaded=false
for host in fw.gl-inet.com fw.gl-inet.cn; do
    if curl --proto '=https' --proto-redir '=https' -fLsS --connect-timeout 15 --max-time 180 --retry 2 \
        "https://$host/firmware/mt3600be/testing/$firmware" -o "$stage/image"; then
        printf '%s  %s\n' "$sha" "$stage/image" | sha256sum -c -
        downloaded=true
        break
    fi
done
"$downloaded"
tar -xOf "$stage/image" sysupgrade-glinet_gl-mt3600be/root > "$stage/root.squashfs"
# Recreate both the chroot and the browser inputs from verified artifacts.
fixture_output=${LUCI_BROWSER_FIXTURE:-}
for attempt in 1 2; do
    root=$stage/root-$attempt
    unsquashfs -no-progress -d "$root" "$stage/root.squashfs" > /dev/null
    echo 'Verified official MT3600BE 4.11.0 beta2-1204 root filesystem'
    mkdir -p "$root/tmp/sysinfo" "$root/rom/etc/apk" "$root/rom/www"
    cp "$root/etc/apk/arch" "$root/rom/etc/apk/arch"
    cp "$root/www/gl_home.html" "$root/rom/www/gl_home.html"
    mkdir -p "$root/rom/etc/nginx/conf.d"
    cp "$root/etc/nginx/conf.d/gl.conf" "$root/rom/etc/nginx/conf.d/gl.conf"
    printf 'glinet,gl-mt3600be\n' > "$root/tmp/sysinfo/board_name"
    [[ -e "$root/dev/null" ]] || mknod -m 666 "$root/dev/null" c 1 3
    target() { chroot "$root" /bin/busybox env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root "$@"; }
    target /bin/cat /etc/glversion
    target /usr/bin/apk --version
    default_arch=$(target /usr/bin/apk --print-arch)
    printf 'APK compiled architecture: %s\n' "$default_arch"
    case "$default_arch" in aarch64|aarch64_cortex-a53) ;; *) exit 1 ;; esac
    test "$(target /bin/sed -n '1p' /etc/apk/arch)" = aarch64_cortex-a53
    test "$(target /bin/cat /etc/version.build)" = 1204
    if [[ ${1:-} == --base ]]; then exit 0; fi

    # Export the factory panel before any package or appearance test changes it.
    # Only public presentation assets are copied. Do not traverse firmware symlinks.
    if [[ -n $fixture_output ]]; then
        export LUCI_BROWSER_FIXTURE=$stage/ui-$attempt
        mkdir -p "$LUCI_BROWSER_FIXTURE/gl-www"
        cd "$root/www"
        install -m 0644 gl_home.html "$LUCI_BROWSER_FIXTURE/gl-www/"
        for dir in js views i18n theme css; do
            [[ -d $dir && ! -L $dir ]] || continue
            while IFS= read -r -d '' file; do
                install -D -m 0644 "$file" "$LUCI_BROWSER_FIXTURE/gl-www/$file"
            done < <(find "$dir" -type f -print0)
        done
        cd "$stage"
    fi

    mkdir -p "$root/tmp/personal"
    if [[ $attempt == 1 ]]; then python3 "$component/build/release.py" "$stage/release"; fi
    (cd "$stage/release" && sha256sum -c SHA256SUMS)
    tar -xzf "$stage"/release/mt3600be-op25-*.tar.gz -C "$root/tmp/personal" --strip-components=1
    target /bin/sh /tmp/personal/install.sh check
    printf 'glinet,gl-mt6000\n' > "$root/tmp/sysinfo/board_name"
    if target /bin/sh /tmp/personal/install.sh check; then echo 'Unexpected acceptance of the wrong router' >&2; exit 1; fi
    printf 'glinet,gl-mt3600be\n' > "$root/tmp/sysinfo/board_name"
    target /bin/sh -c 'cd /tmp/personal/assets && sha256sum -c SHA256SUMS'
    target /usr/bin/apk add --simulate --no-network --allow-untrusted --repositories-file /dev/null /tmp/personal/assets/glinjector-3.0.7-r11.apk
    if bash "$component/tests/firmware-install-test.sh" "$root"; then break; else rc=$?; fi
    if [[ $rc != 75 || ! -f $root/tmp/personal-ci/apk-interrupted ]]; then exit "$rc"; fi
    if [[ $attempt == 2 ]]; then
        echo '::error::APK download interrupted again on the fresh firmware root.'
        exit "$rc"
    fi
    echo '::warning::APK transfer interrupted (wget 4 or PassWall Geo wget 8, matching package). Repeating installation once on a fresh firmware root.'
done
bash "$component/tests/defaults.sh" "$root"

# Check the actual vendor firewall view while keeping the router firewall offline.
firewall_view=$root/www/luci-static/resources/view/status/nftables.js
target /bin/sh /tmp/personal/firewall-view-fix/install.sh uninstall
before_firewall=$(sha256sum "$firewall_view")
target /bin/sh /tmp/personal/firewall-view-fix/install.sh install
target /bin/sh /tmp/personal/firewall-view-fix/install.sh check
node --check "$firewall_view"
node "$component/firewall-view-fix/test.cjs" "$firewall_view"
target /bin/sh /tmp/personal/firewall-view-fix/install.sh uninstall
[[ $(sha256sum "$firewall_view") == "$before_firewall" ]]

cache_control=/tmp/personal/view-cache-fix/install.sh
view_template=$root/usr/share/ucode/luci/template/view.ut
target /bin/sh "$cache_control" uninstall
before_template=$(sha256sum "$view_template")
target /bin/sh "$cache_control" install
render_template() {
    target /usr/bin/ucode -e '
        const scope = { include: () => {}, _: s => s, view: ARGV[0] };
        const template = loadfile(ARGV[1], { raw_mode: false });
        print(render(call, template, null, scope));
    ' "$1" "${2:-/usr/share/ucode/luci/template/view.ut}"
}
# The stock squashfs can omit the network/hosts route. Check that a fresh
# install leaves it alone, then exercise the same Ucode cache path with
# the shipped module in the isolated test root. Never alter the real menu.
host_view=$root/www/luci-static/resources/view/network/hosts.js
host_menu=/usr/share/luci/menu.d/luci-mod-network.json
host_fixture=false
if [[ -f $root$host_menu ]] && [[ $(target /usr/bin/jsonfilter -i "$host_menu" -e '@["admin/network/hosts"].action.path' || :) == network/hosts ]]; then
    target /bin/sh /tmp/personal/hosts-fix/install.sh check
    cmp "$component/hosts-fix/hosts.js" "$host_view"
else
    [[ ! -e $host_view && ! -L $host_view && ! -e $root/usr/libexec/mt3600be-hosts ]]
    [[ $(render_template network/hosts) != *-glui1-* ]]
    echo 'No network/hosts menu in this image. Testing cache with a temporary copy of the released module.'
    install -D -m 0644 "$root/tmp/personal/hosts-fix/hosts.js" "$host_view"
    host_fixture=true
fi
for view in network/interfaces network/hosts status/channel_analysis status/nftables pw2-platform/catalog mt3600be-routing/overview status/overview; do
    page=$(render_template "$view")
    if [[ $view == status/overview ]]; then
        [[ $page != *-glui1-* ]]
    else
        [[ $page == *-glui1-* ]] || { echo "Missing per-view key for $view" >&2; exit 1; }
    fi
    if [[ -n ${LUCI_BROWSER_FIXTURE:-} ]]; then
        mkdir -p "$LUCI_BROWSER_FIXTURE/rendered/${view%/*}"
        printf '%s\n' "$page" > "$LUCI_BROWSER_FIXTURE/rendered/$view.html"
    fi
done
if [[ $host_fixture == true ]]; then
    rm -- "$host_view"
    [[ $(render_template network/hosts) != *-glui1-* ]]
fi
# Render synthetic legacy-table states through the same firmware interpreter.
# Substitute only the proc path in a test copy; the host kernel is never touched.
fixture_dir=/tmp/personal-ci/legacy-tables
target /bin/mkdir "$fixture_dir"
target /bin/sh -c 'sed "s|/proc/net/|$1/|g" /usr/share/ucode/luci/template/view.ut > "$1/view.ut"' sh "$fixture_dir"
marker='data-gl-legacy-tables="empty"'
[[ $(render_template status/nftables "$fixture_dir/view.ut") != *"$marker"* ]]
target /bin/sh -c ': > "$1/ip_tables_names"; : > "$1/ip6_tables_names"' sh "$fixture_dir"
[[ $(render_template status/nftables "$fixture_dir/view.ut") == *"$marker"* ]]
[[ $(render_template network/interfaces "$fixture_dir/view.ut") != *"$marker"* ]]
target /bin/sh -c 'echo filter > "$1/ip6_tables_names"' sh "$fixture_dir"
[[ $(render_template status/nftables "$fixture_dir/view.ut") != *"$marker"* ]]
target /bin/sh "$cache_control" uninstall
[[ $(sha256sum "$view_template") == "$before_template" ]]

# Pass only the public LuCI resources to an unprivileged browser on the runner.
if [[ -n ${LUCI_BROWSER_FIXTURE:-} ]]; then
    fixture=$LUCI_BROWSER_FIXTURE
    mkdir -p -m 0755 "$fixture"
    for name in pw2-platform-catalog mt3600be-routing; do
        install -m 0644 "$root/usr/share/luci/menu.d/$name.json" "$fixture/$name.json"
    done
    mkdir -p "$fixture/www/luci-static/bootstrap"
    target /bin/sh /tmp/personal/interfaces-fix/install.sh uninstall
    target /bin/sh /tmp/personal/channel-fix/install.sh uninstall
    cp -R "$root/www/luci-static/resources" "$fixture/www/luci-static/"
    mkdir -p "$fixture/argon-css"
    cp "$root/www/luci-static/argon/css/"{base,admin}.css "$fixture/argon-css/"
    # Exercise the actual installed footers, including each one's is_login
    # argument to page_scripts.ut, with the firmware's own template engine.
    for part in footer footer_login; do
        output=argon-menu.html
        if [[ $part == footer_login ]]; then output=argon-login.html; fi
        target /usr/bin/ucode -e '
            const prefix = "/usr/share/ucode/luci/template/";
            const options = { raw_mode: false };
            const scope = {
                theme: "argon", ctx: { path: ["admin","quickstart"] },
                version: { luciname:"LuCI", luciversion:"fixture", distname:"OpenWrt",
                    distversion:"fixture", distrevision:"1", disturl:"/" },
                entityencode: s => s,
                include: (name, args) => {
                    assert(name == "themes/argon/page_scripts");
                    const child = loadfile(prefix + name + ".ut", options);
                    print(render(call, child, null, { ctx: {path:["admin","quickstart"]}, is_login:args.is_login }));
                }
            };
            const parent = loadfile(prefix + "themes/argon/" + ARGV[0] + ".ut", options);
            print(render(call, parent, null, scope));
        ' "$part" > "$fixture/$output"
    done
    cp "$root/www/luci-static/bootstrap/cascade.css" "$fixture/www/luci-static/bootstrap/"
    target /bin/sh /tmp/personal/interfaces-fix/install.sh install
    install -m 0644 "$root/www/luci-static/resources/view/network/interfaces.js" "$fixture/patched.js"
    target /bin/sh /tmp/personal/channel-fix/install.sh install
    install -m 0644 "$root/www/luci-static/resources/view/status/channel_analysis.js" "$fixture/channel-patched.js"
    [[ ! -e $fixture_output && ! -L $fixture_output ]]
    mv -T -- "$fixture" "$fixture_output"
fi
