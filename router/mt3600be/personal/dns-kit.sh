#!/bin/sh
# Compatibility command. No mutation of the PassWall2 generator.
set -eu
d=$(CDPATH='' cd -- "$(dirname "$0")" && pwd -P)
case "${1:-}" in
    if-supported) exec sh "$d/rule-tools.sh" if-supported ;;
    install) exec sh "$d/rule-tools.sh" stage ;;
    remove) exec sh "$d/rule-tools.sh" detach ;;
    *) exit 2 ;;
esac
