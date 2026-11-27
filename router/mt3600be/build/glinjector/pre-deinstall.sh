#!/bin/sh
set -eu
# Removing this plugin must preserve other extensions and GL firmware changes.
root=${IPKG_INSTROOT:-}
page=$root/www/gl_home.html
if [ -f "$page" ] && grep -Fq 'data-glinjector="local"' "$page"; then
    sed -i 's@<script data-glinjector="local" src="/js/glinjector-local\.js?v=[0-9-]*"></script>@@g' "$page"
fi
rm -f "$root/www/js/glinjector-local.js" "$root/etc/glinjector/.modify.lock"
