#!/bin/sh
# Install the upstream UI with an independent upload guard and retain the previous r9 UI on rollback.
set -eu
umask 077
base=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd)
baseline=/etc/mt3600be-glinjector-recovery
upgrade=/etc/mt3600be-glinjector-upgrade
journal=$baseline
previous_hash=4d7054cf19e24880217de584b19a9cbc2c75b7d874e3c4863c487c948ad7681d
standalone=/usr/libexec/mt3600be-gl-login
bridge=/www/luci-static/resources/mt3600be-luci-login.html
ng=/etc/nginx/conf.d/gl.conf
cfg=/etc/config/glinjector
image=/www/upload/bg_example.jpg
controls='install.sh patch.lua login.js https-login.html'
fail() { echo "$*" >&2; exit 1; }
present() { [ -e "$1" ] || [ -L "$1" ]; }
regular() { [ -f "$1" ] && [ ! -L "$1" ]; }
installed() { apk info -e "glinjector=3.0.7-r$1" >/dev/null 2>&1; }
digest() { sha256sum "$1" | cut -d' ' -f1; }
local_apk() { apk --no-network --no-cache --repositories-file "$repos" --allow-untrusted "$@"; }
page() { lua "$base/page.lua" "$1"; }
ngtest() {
    if pidof nginx >/dev/null 2>&1; then
        nginx -t >/dev/null 2>&1 &&
            nginx -T 2>/dev/null | awk '/^# configuration file \/etc\/nginx\/conf.d\/gl.conf:/ {gl=1}
                /fastcgi_pass[[:space:]]+unix:\/var\/run\/fcgiwrap.socket/ {cgi=1} END {exit !(gl && cgi)}'
    fi
}
serving_workers() {
    for pid in $(pidof nginx || :); do
        [ -r "/proc/$pid/cmdline" ] || continue
        if tr '\000' '\n' < "/proc/$pid/cmdline" | grep -Eq '^nginx: worker process[[:space:]]*$'; then
            printf '%s ' "$pid"
        fi
    done
}
workers_replaced() {
    current_workers=$(serving_workers)
    [ -n "$current_workers" ] || return 1
    for pid in $current_workers; do case " $1 " in *" $pid "*) return 1;; esac; done
}
activate_workers() {
    [ -n "$1" ] || return 0
    ngtest || return 1
    # The vendor post-upgrade may already have reloaded the worker-local
    # RPC cache. Verify turnover, including when its hook silently failed.
    workers_replaced "$1" && return 0
    nginx -s reload || return 1
    for attempt in 1 2 3 4 5 6 7 8; do
        sleep 1
        workers_replaced "$1" && return 0
    done
    return 1
}
verify() {
    installed "$1" && sha256sum -c "$base/$2" >/dev/null &&
        ! present "$bridge" && ! present "$standalone" && ngtest && page current
}
verify_existing() {
    if installed 10; then verify 10 upstream-files.sha256; else verify 11 r11-files.sha256; fi
}
action=${1:-verify}
[ "$(cat /tmp/sysinfo/board_name)" = 'glinet,gl-mt3600be' ] && [ "$(cat /etc/version.build)" = 1204 ] ||
    fail 'Unsupported device or firmware'
case "$action" in verify) verify 11 r11-files.sha256; exit;; verify-existing) verify_existing; exit;; install|rollback) ;; *) fail 'Use install|rollback R11.apk R9.apk REPOS, or verify';; esac
[ "$#" = 4 ] && [ "$(id -u)" = 0 ] || fail 'Expected root and two local APKs plus the local repositories file'
r11=$2; r9=$3; repos=$4
for pkg in "$r9" "$r11"; do
    regular "$pkg" || fail 'Missing local APK'
    case "${pkg##*/}" in glinjector-3.0.7-r9.apk|glinjector-3.0.7-r11.apk) ;; *) fail 'Unexpected APK filename';; esac
    expected=$(awk -v f="${pkg##*/}" '$2==f {n++;hash=$1} END {if(n!=1||length(hash)!=64) exit 1; print hash}' "$base/../assets/SHA256SUMS")
    [ "$(digest "$pkg")" = "$expected" ] || fail 'Local APK checksum mismatch'
done
[ "${r9##*/}" = glinjector-3.0.7-r9.apk ] && [ "${r11##*/}" = glinjector-3.0.7-r11.apk ] || fail 'Incorrect APK order'
[ "$repos" = /dev/null ] || regular "$repos" || fail 'Missing local repositories file'
mkdir -p /var/lock
exec 8>/var/lock/mt3600be-glinjector-upstream.lock
flock -n 8 || fail 'Another GlInjector transaction is active'
work=$(mktemp -d /tmp/glinjector-origin.XXXXXXXX)
armed=0
owned_tmp=''

clear_record() {
    # Both directories were created by this installer. Delete only its named files.
    for entry in backup.tar before.sha256 present absent world mode before-page original-nginx expected-nginx protected after.sha256 phase glinjector-3.0.7-r10.apk; do
        rm -f "$1/$entry" || return 1
    done
    rmdir "$1"
}
restore() {
    prior=$(cat "$journal/mode") || return 1
    recover_workers=$(serving_workers)
    case "$prior" in
        r9) if ! installed 9; then local_apk add --no-scripts --no-commit-hooks "$r9" || return 1; fi
            installed 9 || return 1;;
        r10) regular "$journal/glinjector-3.0.7-r10.apk" &&
                [ "$(digest "$journal/glinjector-3.0.7-r10.apk")" = "$previous_hash" ] || return 1
            if ! installed 10; then local_apk add --no-scripts --no-commit-hooks "$journal/glinjector-3.0.7-r10.apk" || return 1; fi
            installed 10 && sha256sum -c "$base/upstream-files.sha256" >/dev/null || return 1;;
        clean) if installed 10 || installed 11; then local_apk del --no-scripts --no-commit-hooks glinjector || return 1; fi
            if apk info -e glinjector >/dev/null 2>&1; then return 1; fi;;
        *) return 1;;
    esac
    for f in /www/js/glinjector-*.js; do
        present "$f" || continue
        case "${f##*/}" in glinjector-[0-9]*.js)
            basename "$f" | grep -Eq '^glinjector-[0-9]+\.js$' && regular "$f" && rm "$f" || return 1;;
        glinjector-local.js) :;; *) return 1;; esac
    done
    while IFS= read -r f; do
        if present "/$f"; then regular "/$f" && rm -f "/$f" || return 1; fi
    done < "$journal/absent"
    if grep -Fqx 'usr/libexec/mt3600be-gl-login/install.sh' "$journal/present"; then
        [ ! -L "$standalone" ] && mkdir -p "$standalone" && chmod 700 "$standalone" || return 1
    fi
    tar -xpf "$journal/backup.tar" -C / && (cd / && sha256sum -c "$journal/before.sha256" >/dev/null) || return 1
    # Let APK own world. Its path pin can differ after a local version change.
    # Restore the original bytes only when the complete set of other entries still matches.
    if ! cmp -s /etc/apk/world "$journal/world"; then
        sed '/^glinjector\([@<>=~].*\)\{0,1\}$/d' /etc/apk/world > "$work/others" || return 1
        sed '/^glinjector\([@<>=~].*\)\{0,1\}$/d' "$journal/world" > "$work/old-others" || return 1
        if cmp -s "$work/others" "$work/old-others"; then
            cp -p "$journal/world" /etc/apk/world || return 1
        fi
    fi
    if pidof nginx >/dev/null 2>&1; then
        [ -n "$recover_workers" ] && activate_workers "$recover_workers" || return 1
    fi
    echo 'Previous GlInjector state restored'
}
finish() {
    code=$?
    trap - EXIT HUP INT TERM
    if [ "$armed" = 1 ]; then
        if restore; then clear_record "$journal" || code=1
        else echo "Recovery needs attention; retained $journal" >&2; code=1; fi
    fi
    if [ -n "$owned_tmp" ] && [ -d "$owned_tmp" ]; then clear_record "$owned_tmp" || code=1; fi
    rm -f "$work/others" "$work/old-others" "$work/protected" "$work/gl.template"
    rmdir "$work" || code=1
    exit "$code"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM
protected() {
    for f in /etc/config/network /etc/config/dhcp /etc/config/firewall /etc/config/passwall2 /etc/config/wireless /etc/AdGuardHome/config.yaml /etc/bistu_auth.conf; do
        if [ -f "$f" ]; then sha256sum "$f"; else echo "absent $f"; fi
    done
}
# A one-time r10 upgrade has its own recovery record. An older r9 checkpoint
# belongs to the owner and survives both a successful upgrade and a failure.
if present "$upgrade"; then
    journal=$upgrade
    [ -d "$journal" ] && [ ! -L "$journal" ] && regular "$journal/phase" || fail 'Unexpected upgrade recovery directory'
    case "$(cat "$journal/phase")" in
        pending) restore && clear_record "$journal" || fail 'Could not restore the interrupted r10 upgrade'
            fail 'Previous r10 restored; repeat the upgrade if wanted';;
        ready) verify 11 r11-files.sha256 >/dev/null && clear_record "$journal" || fail 'Could not finish the r11 upgrade';;
        *) fail 'Unknown r10 upgrade recovery state';;
    esac
    journal=$baseline
fi
if present "$journal"; then
    [ -d "$journal" ] && [ ! -L "$journal" ] && regular "$journal/phase" || fail 'Unexpected recovery directory'
    phase=$(cat "$journal/phase")
    case "$phase" in
        pending) restore && clear_record "$journal" || fail 'Could not recover interrupted migration'
            fail 'Interrupted migration recovered; repeat installation if wanted';;
        ready) ;;
        *) fail 'Unknown recovery state';;
    esac
fi
if [ "$action" = rollback ]; then
    [ -d "$journal" ] && [ "$(cat "$journal/mode")" = r9 ] || fail 'No r9 migration to roll back'
    verify_existing >/dev/null && sha256sum -c "$journal/after.sha256" >/dev/null || fail 'The installed GlInjector files have changed since migration'
    echo pending > "$journal/phase"
    restore && clear_record "$journal" || fail 'Rollback failed; recovery files retained'
    exit 0
fi
if installed 11; then verify 11 r11-files.sha256; exit; fi
if installed 10; then
    prior=r10
    before_page=$(verify 10 upstream-files.sha256) || fail 'Unexpected installed r10 state'
    old_apk=${GLINJECTOR_PREVIOUS_APK:-}
    regular "$old_apk" && [ "$(digest "$old_apk")" = "$previous_hash" ] ||
        fail 'To upgrade r10, provide the previously verified r10 APK using GLINJECTOR_PREVIOUS_APK'
    journal=$upgrade
else
    ! present "$journal" || fail 'The saved migration and installed package disagree'
    ngtest || fail 'Existing GL nginx configuration failed its check'
    ! present /etc/nginx/gl-conf.d/luci-fixed.conf || fail 'An existing file owns the upstream nginx include path'
    if grep -Eqs '^[[:space:]]*location[[:space:]]+([=~^*]+[[:space:]]+)?/(ubus|luci-static/)[[:space:]]*\{' "$ng" /etc/nginx/gl-conf.d/*.conf; then
        fail 'An existing nginx location conflicts with upstream GlInjector'
    fi
    before_page=$(page previous)
    if installed 9; then
        prior=r9
        sha256sum -c "$base/r9-files.sha256" >/dev/null || fail 'Modified files in the previous APK'
        case "$(digest /etc/glinjector/core.js)" in
            097f4360a2e1cf06740d6ca0bbdef7161cf372fca0ceeace50b7a230a6d985a2)
                ! present "$standalone" && ! present "$bridge" || fail 'Unexpected previous login assets';;
            2c17acaf18f7e4cae99adc390ba96e01fab3f1e9c9c633c4ce16b3f4b4530d4d)
                [ -d "$standalone" ] && [ ! -L "$standalone" ] || fail 'Missing r9 standalone controls'
                for f in $controls; do regular "$standalone/$f" && cmp -s "$standalone/$f" "$base/../gl-login-fix/$f" || fail 'Changed r9 standalone controls'; done
                [ "$(ls -A "$standalone" | wc -l)" -eq 4 ] && sh "$standalone/install.sh" check || fail 'Incomplete previous login fix';;
            *) fail 'Unknown previous login template';;
        esac
    else
        ! apk info -e glinjector >/dev/null 2>&1 || fail 'Unsupported GlInjector release'
        prior=clean
        [ "$before_page" = inactive ] && ! present "$standalone" && ! present "$bridge" || fail 'Unmanaged GlInjector artifacts exist'
        for f in "$cfg" "$image"; do ! present "$f" || fail 'Unmanaged GlInjector file exists'; done
        while read -r hash f; do ! present "$f" || fail 'Unmanaged upstream payload already exists'; done < "$base/r11-files.sha256"
    fi
fi
if [ "$prior" != clean ]; then
    previous_manifest=$base/r9-files.sha256
    if [ "$prior" = r10 ]; then previous_manifest=$base/upstream-files.sha256; fi
    while read -r hash f; do
        present "$f" || continue
        [ "$f" != /etc/glinjector/core.js ] || continue
        awk -v path="$f" '$2 == path {found=1} END {exit !found}' "$previous_manifest" ||
            fail "A new GlInjector payload path is already in use: $f"
    done < "$base/r11-files.sha256"
fi
[ -z "$(uci -q changes glinjector)" ] || fail 'Save or discard staged GlInjector changes first'
old_workers=$(serving_workers)
if pidof nginx >/dev/null 2>&1; then [ -n "$old_workers" ] || fail 'Cannot identify GL nginx workers'; fi
local_apk add --simulate "$r11" >/dev/null || fail 'Offline APK preflight failed'
owned_tmp=$(mktemp -d /etc/.mt3600be-glinjector.XXXXXXXX)
if [ "$prior" = r10 ]; then
    cp "$old_apk" "$owned_tmp/glinjector-3.0.7-r10.apk"
    [ "$(digest "$owned_tmp/glinjector-3.0.7-r10.apk")" = "$previous_hash" ] || fail 'r10 rollback file changed during staging'
fi
printf '%s\n' "$prior" > "$owned_tmp/mode"
printf '%s\n' "$before_page" > "$owned_tmp/before-page"
cp -p /etc/apk/world "$owned_tmp/world"
cp -p "$ng" "$owned_tmp/original-nginx"
sed '/cgi-bin/,/}/{/X-Frame-Options/d;}' "$ng" > "$owned_tmp/expected-nginx"
protected > "$owned_tmp/protected"
: > "$owned_tmp/present"; : > "$owned_tmp/absent"
remember() {
    if present "$1"; then regular "$1" || fail "Unexpected file type: $1"; printf '%s\n' "${1#/}" >> "$owned_tmp/present"
    else printf '%s\n' "${1#/}" >> "$owned_tmp/absent"; fi
}
for f in "$ng" /etc/nginx/gl-conf.d/luci-fixed.conf /www/gl_home.html /www/js/glinjector-local.js "$cfg" "$cfg.apk-new" "$image" "$image.apk-new" "$bridge"; do remember "$f"; done
if [ "$prior" = r9 ]; then remember /etc/glinjector/core.js; fi
if [ "$prior" = r10 ]; then
    for f in /www/js/glinjector-[0-9]*.js; do if present "$f"; then remember "$f"; fi; done
fi
for f in $controls; do remember "$standalone/$f"; done
(cd /
    set --
    while IFS= read -r f; do set -- "$@" "$f"; done < "$owned_tmp/present"
    tar -cpf "$owned_tmp/backup.tar" "$@"
    sha256sum "$@" > "$owned_tmp/before.sha256"
)
echo pending > "$owned_tmp/phase"
mv "$owned_tmp" "$journal"; owned_tmp=''
armed=1
if [ -d "$standalone" ]; then sh "$standalone/install.sh" uninstall; fi
if [ "$prior" = r10 ]; then
    # The original UI, configuration, public paths and services are already active.
    # No upstream lifecycle hook or configuration save is needed for the guard.
    local_apk add --no-scripts --no-commit-hooks "$r11"
else
    local_apk add "$r11"
fi
activate_workers "$old_workers" || fail 'New GL nginx workers did not activate'
(cd / && for f in etc/config/glinjector www/upload/bg_example.jpg; do
    if grep -Fqx "$f" "$journal/present"; then
        expected=$(awk -v path="$f" '$2==path {print $1}' "$journal/before.sha256")
        if ! regular "$f" || [ "$(digest "$f")" != "$expected" ]; then tar -xpf "$journal/backup.tar" "$f"; fi
    fi
done)
if [ "$before_page" = active ] && [ "$prior" != r10 ]; then
    page apply
    # An unchanged UCI value can still be serialized differently by commit.
    (cd / && tar -xpf "$journal/backup.tar" etc/config/glinjector)
fi
[ "$(verify 11 r11-files.sha256)" = "$before_page" ] || fail 'GlInjector activation state changed'
if [ "$prior" = r10 ]; then
    (cd / && sha256sum -c "$journal/before.sha256" >/dev/null) || fail 'Existing r10 appearance or configuration changed'
else
    cmp "$ng" "$journal/expected-nginx" || fail 'Unexpected nginx configuration changes'
fi
protected > "$work/protected"
cmp "$journal/protected" "$work/protected" || fail 'An unrelated router configuration changed'
sha256sum "$ng" /www/gl_home.html "$cfg" "$image" > "$journal/after.sha256"
echo ready > "$journal/phase"
armed=0
if [ "$prior" != r9 ]; then clear_record "$journal"; fi
echo "Upstream GlInjector ready ($before_page)"
