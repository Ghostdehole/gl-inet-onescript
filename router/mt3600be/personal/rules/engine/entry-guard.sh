#!/bin/sh
# PassWall2 uses one path for both exec and mv. Protect only our own small
# entry point. Never mount the upstream package, UCI files or real cores.
set -eu
umask 077
home=/usr/libexec/routing-rules/engine
file=$home/launch.sh
list=/etc/mt3600be-routing/files
dir=/tmp/mt3600be-routing
record=$dir/entry.mount
info=/proc/self/mountinfo
entry(){ printf '%s\n' '#!/bin/sh' '. /usr/libexec/routing-rules/engine/launch-core.sh'; }
single(){ [ -f "$1" ] && [ ! -L "$1" ] && [ "$(ls -ldn "$1" | awk '{print $2}')" = 1 ]; }
sha(){ sha256sum "$1" | cut -d' ' -f1; }
# Accept exactly one self-bind. Neither a parent's mount, another source
# nor stacked mounts authorize an unmount.
inspect(){
    [ -r "$info" ] || return 75
    awk -v p="$file" '$5==p {
        n++; if ($4!=p || $1!~/^[0-9]+$/) exit 1
        print $1, $3, ((","$6",") ~ /,ro,/ ? "ro" : "rw")
    } END {if(n>1) exit 1}' "$info"
}
identity(){
    local ino
    single "$file" || return 1
    ino=$(ls -id "$file" | awk '{print $1}')
    case "$ino" in ''|*[!0-9]*) return 1;; esac
    printf '%s %s\n' "$(printf '%s\n' "$1" | cut -d' ' -f1-2)" "$ino"
}
ours(){
    local id
    [ -n "$1" ] && single "$record" && id=$(identity "$1") &&
        [ -n "$id" ] && [ "$(cat "$record")" = "$id" ]
}
readonly_entry(){
    local row
    row=$(inspect) || return 1
    case "$row" in *' ro') ;; *) return 1;; esac
    ours "$row" && [ -x "$file" ] && entry | cmp -s - "$file"
}
unlock(){
    local row
    row=$(inspect) || return $?
    if [ -n "$row" ];then
        ours "$row" || return 1
        /bin/umount "$file" || return 1
        row=$(inspect) && [ -z "$row" ] || return 1
    fi
    rm -f "$record"
}
# ARM64 musl and pure-Go files from the verified 1.14.11 archives. Compare
# bytes, never execute a file that might have replaced the entry point.
known_core(){
    single "$file" || return 1
    case "$(sha "$file")" in
        64063d770d2d366090b59e7f66b80f4c30c8f63b7e6a17620ccfe3723972ba74|c7abde4741ec364851f78105efdc369a9abc3f5cd91fb726ee26ae165ae412ef) return 0 ;;
        *) cmp -s "$file" /usr/bin/sing-box ;;
    esac
}
# Repair only the deterministic stub installed by this version. Never run
# a replacement to learn its version. Unknown overrides stay untouched.
repair(){
    local expected before now temp
    single "$list" && single "$home/launch-core.sh" && [ -x "$home/launch-core.sh" ] || return 1
    expected=$(entry | sha256sum | cut -d' ' -f1)
    awk -v p="$file" -v h="$expected" '$2==p {n++;if($1!=h) bad=1} END{exit !(n==1&&!bad)}' "$list" || return 1
    before=missing
    if [ -e "$file" ] || [ -L "$file" ];then
        single "$file" || return 1
        before=$(sha "$file")
        if [ "$before" = "$expected" ] && [ -x "$file" ];then return 0;fi
        [ "$before" = "$expected" ] || known_core || return 1
    fi
    "$home/state.sh" dependencies || return 1
    temp=$(mktemp "$home/.entry.XXXXXXXX") || return 1
    now=missing
    if [ -e "$file" ] || [ -L "$file" ];then
        single "$file" && now=$(sha "$file") || { rm -f "$temp";return 1; }
    fi
    if [ "$now" = "$before" ] && entry >"$temp" && [ "$(sha "$temp")" = "$expected" ] &&
        sh -n "$temp" && chmod 755 "$temp" && mv -f "$temp" "$file";then
        logger -t routing-rules 'Restored verified sing-box adapter entry' || :
        return 0
    fi
    rm -f "$temp";return 1
}
test ! -L "$home" && test ! -L "$dir" && test ! -L "$record" && test ! -L "$dir/entry.lock" || exit 1
case "${1:-}" in
    status) readonly_entry;exit $? ;;
    replaced) known_core;exit $? ;;
    on|off) ;;
    *) exit 2 ;;
esac
[ -d "$dir" ] || mkdir -m 700 "$dir"
exec 6>"$dir/entry.lock"
flock -n 6 || exit 1
if [ "$1" = off ];then
    if [ ! -r "$info" ] && [ ! -e "$record" ];then exit 0;fi
    unlock;exit $?
fi
test "$(uci -q get 'passwall2.@global_app[0].sing_box_file')" = "$file"
if readonly_entry;then exit 0;fi
if [ -r "$info" ];then unlock;fi
repair
"$home/state.sh" integrity
[ -r "$info" ] && [ -x /bin/mount ] && [ -x /bin/umount ] || exit 75
/bin/mount -o bind "$file" "$file" || exit 75
row=$(inspect) && [ -n "$row" ] || exit 1
identity "$row" >"$record" || exit 1
if /bin/mount -o remount,bind,ro "$file" "$file" && readonly_entry;then exit 0;fi
unlock
exit 75
