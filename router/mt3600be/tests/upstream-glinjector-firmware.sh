#!/usr/bin/env bash
# Only copies of the authenticated firmware in an isolated ARM64 CI environment are modified.
set -Eeuo pipefail
[[ $# == 1 && $(id -u) == 0 && $(uname -m) == aarch64 && ${GITHUB_ACTIONS:-} == true ]]
original=$(realpath -e -- "$1")
[[ $original != / && -d $original/tmp/personal-ci && -f $original/tmp/personal/install.sh ]]
: "${GLINJECTOR_HISTORY:?missing historical APKs and installer}"
history=/tmp/personal-ci/historical
target() {
    unshare --net --pid --fork --kill-child chroot "$root" /bin/busybox env -i \
        PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root "$@"
}
snapshot() {
    target /bin/sh -ec '
        for f in /etc/apk/world /etc/nginx/conf.d/gl.conf /etc/nginx/gl-conf.d/luci-fixed.conf \
            /etc/config/glinjector /etc/glinjector/core.js /www/gl_home.html /www/js/glinjector-*.js \
            /www/upload/bg_example.jpg /www/luci-static/resources/mt3600be-luci-login.html \
            /usr/libexec/mt3600be-gl-login/* /etc/mt3600be-glinjector-recovery/* \
            /etc/config/network /etc/config/firewall /etc/config/uhttpd /etc/config/passwall2; do
            if [ -f "$f" ]; then sha256sum "$f"; else echo "absent $f"; fi
        done'
}
component() { target /bin/busybox env "GLINJECTOR_PREVIOUS_APK=$old_apk" /bin/sh /tmp/personal/install.sh glinjector; }

for revision in 9 10; do
    root=$(mktemp -d)
    cp -a --reflink=auto "$original/." "$root/"
    mkdir -p "$root$history/assets"
    cp -R "$GLINJECTOR_HISTORY"/{install.sh,glinjector-upstream,gl-login-fix} "$root$history/"
    cp "$GLINJECTOR_HISTORY"/assets/{SHA256SUMS,glinjector-3.0.7-r9.apk,glinjector-3.0.7-r10.apk} "$root$history/assets/"
    target /bin/sh "$history/install.sh" glinjector
    target /usr/bin/apk info -e 'glinjector=3.0.7-r9'
    target /usr/bin/lua5.1 - <<'LUA'
local api = dofile("/usr/lib/oui-httpd/rpc/glinjector")
local cfg = '{"style":{"login":{"background":{"url":"/upload/bg_example.jpg"}},"system":{"wide_mode":true}},"misc":{},"navbar":{"buttons":[]}}'
api.set_config({json=cfg})
assert(api.get_config().json == cfg)
LUA
    target /bin/sh -ec 'printf %s fixture-image >> /www/upload/bg_example.jpg'
    if [[ $revision == 10 ]]; then
        target /bin/sh "$history/install.sh" glinjector-upstream
    fi
    target /usr/bin/apk info -e "glinjector=3.0.7-r$revision"
    old_apk="$history/assets/glinjector-3.0.7-r$revision.apk"
    before=$(snapshot)
    owner_state=$(target sha256sum /etc/config/glinjector /www/upload/bg_example.jpg)
    if (old_apk="$history/assets/SHA256SUMS"; component); then exit 1; fi
    [[ $(snapshot) == "$before" ]]
    manifest="$root/tmp/personal/glinjector-upstream/r11-files.sha256"
    cp "$manifest" "$root/tmp/personal-ci/r11-files.original"
    sed -i '1s/^[^ ]*/0000000000000000000000000000000000000000000000000000000000000000/' "$manifest"
    if component > "$root/tmp/personal-ci/failed-upgrade.log" 2>&1; then exit 1; fi
    grep -Fq 'Previous GlInjector state restored' "$root/tmp/personal-ci/failed-upgrade.log" ||
        { cat "$root/tmp/personal-ci/failed-upgrade.log"; exit 1; }
    target /usr/bin/apk info -e "glinjector=3.0.7-r$revision"
    [[ $(snapshot) == "$before" ]]
    cp "$root/tmp/personal-ci/r11-files.original" "$manifest"
    component
    [[ $(target /bin/sh /tmp/personal/glinjector-upstream/install.sh verify) == active ]]
    [[ $(target sha256sum /etc/config/glinjector /www/upload/bg_example.jpg) == "$owner_state" ]]
    after=$(snapshot)
    component
    [[ $(snapshot) == "$after" ]]
    target /bin/sh -ec 'test ! -e /etc/mt3600be-glinjector-upgrade'
    echo "PASS: r$revision migration restores the active pre-upgrade state on failure, then retries to r11."
done
