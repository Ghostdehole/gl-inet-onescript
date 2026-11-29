#!/usr/bin/env bash
# Run only on a disposable ARM64 Linux CI runner. No host devices or live router are used.
set -euo pipefail
[[ $(uname -m) == aarch64 && $(id -u) == 0 && ${GITHUB_ACTIONS:-} == true ]]
component=$(cd "$(dirname "$0")/.." && pwd)
stage=$(mktemp -d)
root=$stage/root
firmware=mt3600be-4.11.0_beta2-1204-1113-1794568402.bin
sha=f7fe329a7d0fb786caa320c7714fdf3fb3215ac83501dbfa55283ea91aa02890
downloaded=false
for host in fw.gl-inet.com fw.gl-inet.cn; do
    if curl --proto '=https' --proto-redir '=https' -fLsS --connect-timeout 15 --max-time 180 --retry 2 \
        "https://$host/firmware/mt3600be/testing/$firmware" -o "$stage/image" &&
        printf '%s  %s\n' "$sha" "$stage/image" | sha256sum -c -; then
        downloaded=true
        break
    fi
done
"$downloaded"
tar -xOf "$stage/image" sysupgrade-glinet_gl-mt3600be/root > "$stage/root.squashfs"
unsquashfs -no-progress -d "$root" "$stage/root.squashfs" > /dev/null
echo 'Verified official MT3600BE 4.11.0 beta2-1204 root filesystem'
mkdir -p "$root/tmp/sysinfo" "$root/rom/etc/apk" "$root/rom/www"
cp "$root/etc/apk/arch" "$root/rom/etc/apk/arch"
cp "$root/www/gl_home.html" "$root/rom/www/gl_home.html"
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

mkdir -p "$root/tmp/personal"
python3 "$component/build/release.py" "$stage/release"
(cd "$stage/release" && sha256sum -c SHA256SUMS)
tar -xzf "$stage"/release/mt3600be-op25-*.tar.gz -C "$root/tmp/personal" --strip-components=1
target /bin/sh /tmp/personal/install.sh check
printf 'glinet,gl-mt6000\n' > "$root/tmp/sysinfo/board_name"
if target /bin/sh /tmp/personal/install.sh check; then echo 'Unexpected acceptance of the wrong router' >&2; exit 1; fi
printf 'glinet,gl-mt3600be\n' > "$root/tmp/sysinfo/board_name"
target /bin/sh -c 'cd /tmp/personal/assets && sha256sum -c SHA256SUMS'
cp "$component/build/glinjector/"{test-rpc.lua,rpc.lua} "$root/tmp/personal/"
target /usr/bin/lua5.1 /tmp/personal/test-rpc.lua /tmp/personal/rpc.lua
target /usr/bin/apk add --simulate --no-network --allow-untrusted --repositories-file /dev/null /tmp/personal/assets/glinjector-3.0.7-r9.apk
bash "$component/tests/firmware-install-test.sh" "$root"
bash "$component/tests/defaults.sh" "$root"

# Pass only the public LuCI resources to an unprivileged browser on the runner.
if [[ -n ${LUCI_BROWSER_FIXTURE:-} ]]; then
    fixture=$LUCI_BROWSER_FIXTURE
    mkdir -m 0755 "$fixture"
    mkdir -p "$fixture/www/luci-static/bootstrap"
    target /bin/sh /tmp/personal/interfaces-fix/install.sh uninstall
    target /bin/sh /tmp/personal/channel-fix/install.sh uninstall
    cp -R "$root/www/luci-static/resources" "$fixture/www/luci-static/"
    cp "$root/www/luci-static/bootstrap/cascade.css" "$fixture/www/luci-static/bootstrap/"
    target /bin/sh /tmp/personal/interfaces-fix/install.sh install
    install -m 0644 "$root/www/luci-static/resources/view/network/interfaces.js" "$fixture/patched.js"
    target /bin/sh /tmp/personal/channel-fix/install.sh install
    install -m 0644 "$root/www/luci-static/resources/view/status/channel_analysis.js" "$fixture/channel-patched.js"
fi
