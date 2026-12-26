#!/bin/sh
# The old inode is the journal. Only its removal *after* health checks
# commits the upgrade. All renames remain on the filesystem of the binary.
set -eu
umask 077
real=/usr/bin/sing-box
dir=/usr/bin/.mt3600be-sing-box
prior=$dir/previous
next=$dir/candidate
want=64063d770d2d366090b59e7f66b80f4c30c8f63b7e6a17620ccfe3723972ba74
old=06e34794f5f14a7c5997c61242fef8fe3749b218521901ffaf2cda36f48ff915
plain(){ [ -f "$1" ] && [ ! -L "$1" ]; }
absent(){ [ ! -e "$1" ] && [ ! -L "$1" ]; }
valid(){ plain "$1" && [ -x "$1" ] && [ "$(sha256sum "$1" | cut -d' ' -f1)" = "$2" ]; }
single(){ plain "$1" && [ "$(ls -ldn "$1" | awk '{print $2}')" = 1 ]; }
owned(){
    [ -d "$dir" ] && [ ! -L "$dir" ] &&
        [ "$(ls -ldn "$dir" | awk '{print $1,$3}')" = "drwx------ $(id -u)" ]
}
remove_empty(){ rmdir "$dir";sync; }
recover(){
    if absent "$dir";then return 0;fi
    owned
    if absent "$prior";then
        # Loss of power immediately after mkdir, commit or restoration.
        absent "$next"
        valid "$real" "$old" || valid "$real" "$want"
        remove_empty
        return 0
    fi
    valid "$prior" "$old"
    if plain "$real" && [ "$real" -ef "$prior" ];then
        # During a copy the candidate may be incomplete. Discard only that
        # private staging file and only while the original inode is active.
        if ! absent "$next";then single "$next";rm "$next";fi
        rm "$prior"
    else
        absent "$next"
        single "$prior"
        single "$real"
        valid "$real" "$want"
        mv -f "$prior" "$real"
        valid "$real" "$old"
        echo restored
    fi
    remove_empty
}
case "${1:-}" in
    stage)
        absent "$dir"
        single "$real"
        valid "$real" "$old"
        valid "$2" "$want"
        mkdir -m 700 "$dir"
        owned
        ln "$real" "$prior"
        valid "$prior" "$old"
        cp "$2" "$next"
        chmod 755 "$next"
        single "$next"
        valid "$next" "$want"
        sync ;;
    activate)
        owned
        plain "$real" && [ "$real" -ef "$prior" ] || exit 1
        valid "$prior" "$old"
        single "$next"
        valid "$next" "$want"
        mv -f "$next" "$real"
        sync ;;
    commit)
        owned
        absent "$next"
        single "$prior"
        valid "$prior" "$old"
        single "$real"
        valid "$real" "$want"
        rm "$prior"
        remove_empty ;;
    recover) recover ;;
    *) exit 2 ;;
esac
