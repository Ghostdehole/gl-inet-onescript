#!/usr/bin/env bash
# Exercise the public installer inside the verified vendor ARM64 root filesystem.
set -Eeuo pipefail
[[ $# == 2 && $(id -u) == 0 && $(uname -m) == aarch64 && ${GITHUB_ACTIONS:-} == true ]]
root=$(realpath -e -- "$1")
[[ $root != / && -d $root/tmp/personal-ci && -f $root/tmp/personal/install.sh ]]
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
    target /usr/bin/apk info -e 'glinjector=3.0.7-r10'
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
for mode in patched plain; do
    if [[ $mode == patched ]]; then
        component gl-login-fix
        target /bin/sh /usr/libexec/mt3600be-gl-login/install.sh check
    else
        component uninstall-gl-login-fix
    fi
    before=$(record "${source_paths[@]}")
    settings=$(record /etc/config/glinjector /www/upload/bg_example.jpg)
    expect_nginx
    component glinjector-upstream
    [[ "$(verify)" == active ]]
    target /usr/bin/apk info -e 'glinjector=3.0.7-r10'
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
    if [[ $mode == patched ]]; then target /bin/sh /usr/libexec/mt3600be-gl-login/install.sh check; fi
    echo "PASS: active r9 ($mode) -> original r10 -> repeat, glinjector and all -> exact r9 rollback."
done
