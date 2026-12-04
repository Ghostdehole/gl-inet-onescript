#!/usr/bin/env bash
# Exercise the public installer inside the verified vendor ARM64 root filesystem.
set -Eeuo pipefail
[[ $# == 2 && $(id -u) == 0 && $(uname -m) == aarch64 && ${GITHUB_ACTIONS:-} == true ]]
root=$(realpath -e -- "$1")
[[ $root != / && -d $root/tmp/personal-ci && -f $root/tmp/personal/install.sh ]]
[[ ! -L $root/dev && ! -L $root/dev/urandom ]]
[[ -e $root/dev/urandom ]] || mknod -m 666 "$root/dev/urandom" c 1 9
[[ -c $root/dev/urandom ]]
scenario=$2
case $scenario in clean|migrated) ;; *) exit 2;; esac
trap 'rc=$?; echo "::error::GlInjector $scenario regression failed at line $LINENO"; exit "$rc"' ERR
target() {
    unshare --net --pid --fork --kill-child chroot "$root" /bin/busybox env -i \
        PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root "$@"
}
component() { target /bin/sh /tmp/personal/install.sh "$1"; }
record() {
    target /bin/sh -ec '
        for path do
            if [ -f "$path" ]; then sha256sum "$path"; else echo "absent $path"; fi
        done
    ' sh "$@"
}
protected() {
    record /etc/config/network /etc/config/wireless /etc/config/dhcp /etc/config/firewall \
        /etc/config/mwan3 /etc/config/multiwan /etc/config/passwall2 /etc/config/uhttpd \
        /etc/AdGuardHome/config.yaml /etc/bistu_auth.conf /etc/init.d/bistu-auth
}
source_paths=(/etc/apk/world /etc/nginx/conf.d/gl.conf /www/gl_home.html /etc/config/glinjector
    /etc/glinjector/core.js /www/js/glinjector-local.js /www/upload/bg_example.jpg
    /www/luci-static/resources/mt3600be-luci-login.html)
for file in install.sh patch.lua login.js https-login.html; do
    source_paths+=("/usr/libexec/mt3600be-gl-login/$file")
done
verify() { target /bin/sh /tmp/personal/glinjector-upstream/install.sh verify; }
[[ "$(target cat /etc/version.build)" == 1204 ]]
[[ "$(target cat /tmp/sysinfo/board_name)" == glinet,gl-mt3600be ]]
[[ "$(target pidof nginx || :)" == "" ]]
before_protected=$(protected)
# The normal boot scripts provide the parent directories for nginx's request buffers and logs.
target /bin/sh -ec 'mkdir -p /tmp/personal-ci/nginx/logs /var/log/nginx /var/lib/nginx'
# The beta2 nginx parses the actual upstream include, without starting a listener,
# signals or a daemon. Boot-time certificates and runtime sockets are not needed.
cat > "$root/tmp/personal-ci/nginx/fixture.conf" <<'NGINX'
worker_processes 1;
error_log stderr notice;
pid /tmp/personal-ci/nginx/nginx.pid;
events { worker_connections 8; }
http {
    access_log off;
    server {
        listen 127.0.0.1:18087;
        include /etc/nginx/gl-conf.d/luci-fixed.conf;
    }
}
NGINX
check_nginx() {
    target nginx -t -p /tmp/personal-ci/nginx/ -c /tmp/personal-ci/nginx/fixture.conf
    target /bin/busybox cmp /etc/nginx/conf.d/gl.conf /tmp/personal-ci/expected-gl.conf
}
expect_nginx() {
    target sed '/cgi-bin/,/}/{/X-Frame-Options/d;}' /etc/nginx/conf.d/gl.conf \
        > "$root/tmp/personal-ci/expected-gl.conf"
}
if [[ $scenario == clean ]]; then
    ! target /usr/bin/apk info -e glinjector >/dev/null 2>&1 || exit 1
    expect_nginx
    component glinjector-upstream
    [[ "$(verify)" == inactive ]]
    target /usr/bin/apk info -e 'glinjector=3.0.7-r11'
    install -m 0644 "$(dirname "$0")/guarded-upload.lua" "$root/tmp/personal-ci/guarded-upload.lua"
    target /usr/bin/lua5.1 /tmp/personal-ci/guarded-upload.lua /usr/libexec/glinjector/upload.lua /www/upload/bg_example.jpg
    check_nginx
    component glinjector-upstream
    [[ "$(verify)" == inactive && "$(protected)" == "$before_protected" ]]
    target /bin/busybox cmp /www/gl_home.html /rom/www/gl_home.html
    echo 'PASS: fresh installation on initialized factory LuCI, unmodified inactive homepage, repeat install.'
    exit 0
fi

# The existing suite leaves a real r9 custom appearance active. Add a marker
# to the sample image to model a user's local replacement independently of UCI.
target /usr/bin/apk info -e 'glinjector=3.0.7-r9'
target /bin/sh -ec 'printf "%s" "ci-local-image" >> /www/upload/bg_example.jpg'
for mode in patched plain existing-r10; do
    if [[ $mode != plain ]]; then
        component gl-login-fix
        target /bin/sh /usr/libexec/mt3600be-gl-login/install.sh check
    else
        component uninstall-gl-login-fix
    fi
    before=$(record "${source_paths[@]}")
    settings=$(record /etc/config/glinjector /www/upload/bg_example.jpg)
    expect_nginx
    if [[ $mode == existing-r10 ]]; then
        # This directory is prepared from the last verified r10 Git commit. It
        # is a CI fixture, never included in the new downloadable release.
        : "${GLINJECTOR_R10_FIXTURE:?missing historical r10 test fixture}"
        prior=/tmp/personal-ci/r10-fixture
        mkdir -p "$root$prior/assets"
        cp -R "$GLINJECTOR_R10_FIXTURE"/{glinjector-upstream,gl-login-fix,install.sh} "$root$prior/"
        cp "$GLINJECTOR_R10_FIXTURE"/assets/{SHA256SUMS,glinjector-3.0.7-r10.apk} "$root$prior/assets/"
        cp "$root/tmp/personal/assets/glinjector-3.0.7-r9.apk" "$root$prior/assets/"
        old_apk="$prior/assets/glinjector-3.0.7-r10.apk"
        target /bin/sh "$prior/install.sh" glinjector-upstream
        [[ "$(target /bin/sh /tmp/personal/glinjector-upstream/install.sh verify-existing)" == active ]]
        snapshot_r10() {
            target /bin/sh -ec 'sha256sum /etc/mt3600be-glinjector-recovery/* /www/js/glinjector-*.js /www/gl_home.html /etc/config/glinjector /etc/apk/world'
        }
        r10_snapshot=$(snapshot_r10)
        # A missing or unrelated local APK must leave the live r10 untouched.
        if component glinjector-upstream; then exit 1; fi
        guarded() { target /bin/busybox env "GLINJECTOR_PREVIOUS_APK=$1" /bin/sh /tmp/personal/install.sh glinjector-upstream; }
        if guarded /tmp/personal/assets/glinjector-3.0.7-r9.apk; then exit 1; fi
        [[ "$(snapshot_r10)" == "$r10_snapshot" ]]
        # Simulate a failure in the verification immediately after the APK
        # transaction, using the shipped code, real database and prior binary.
        # Leave paths intact so the filename preflight still succeeds.
        manifest="$root/tmp/personal/glinjector-upstream/r11-files.sha256"
        cp "$manifest" "$root/tmp/personal-ci/r11-files.original"
        sed -i '1s/^[^ ]*/0000000000000000000000000000000000000000000000000000000000000000/' "$manifest"
        if guarded "$old_apk" > "$root/tmp/personal-ci/failed-upgrade.log" 2>&1; then exit 1; fi
        grep -Fq 'Previous GlInjector state restored' "$root/tmp/personal-ci/failed-upgrade.log" ||
            { cat "$root/tmp/personal-ci/failed-upgrade.log"; exit 1; }
        cp "$root/tmp/personal-ci/r11-files.original" "$manifest"
        target /usr/bin/apk info -e 'glinjector=3.0.7-r10'
        [[ "$(snapshot_r10)" == "$r10_snapshot" ]]
        r9_point=$(target /bin/sh -ec 'sha256sum /etc/mt3600be-glinjector-recovery/*')
        appearance=$(target /bin/sh -ec 'sha256sum /www/js/glinjector-*.js /www/gl_home.html /etc/config/glinjector')
        guarded "$old_apk"
        [[ "$(target /bin/sh -ec 'sha256sum /etc/mt3600be-glinjector-recovery/*')" == "$r9_point" ]]
        [[ "$(target /bin/sh -ec 'sha256sum /www/js/glinjector-*.js /www/gl_home.html /etc/config/glinjector')" == "$appearance" ]]
        target /bin/sh -ec 'test ! -e /etc/mt3600be-glinjector-upgrade'
    else
        component glinjector-upstream
    fi
    [[ "$(verify)" == active ]]
    target /usr/bin/apk info -e 'glinjector=3.0.7-r11'
    check_nginx
    if [[ -n ${LUCI_BROWSER_FIXTURE:-} ]]; then
        install -m 0644 "$root/etc/glinjector/core.js" "$LUCI_BROWSER_FIXTURE/gl-core.js"
    fi
    component glinjector-upstream
    component glinjector
    component all
    [[ "$(verify)" == active && "$(protected)" == "$before_protected" ]]
    [[ "$(record /etc/config/glinjector /www/upload/bg_example.jpg)" == "$settings" ]]
    component rollback-glinjector
    target /usr/bin/apk info -e 'glinjector=3.0.7-r9'
    [[ "$(record "${source_paths[@]}")" == "$before" && "$(protected)" == "$before_protected" ]]
    target /bin/sh -ec 'test ! -e /etc/nginx/gl-conf.d/luci-fixed.conf; test ! -e /etc/mt3600be-glinjector-recovery'
    if [[ $mode != plain ]]; then target /bin/sh /usr/libexec/mt3600be-gl-login/install.sh check; fi
    echo "PASS: active $mode migration to r11, repeat install, glinjector and all, exact r9 rollback."
done
