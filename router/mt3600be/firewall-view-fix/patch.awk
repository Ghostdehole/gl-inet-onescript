# Each substitution must match exactly once in the known LuCI release.
function replace(old, new,    at,tail) {
    at = index(source, old)
    if (!at) exit 1
    tail = substr(source, at + length(old))
    if (index(tail, old)) exit 1
    source = substr(source, 1, at-1) new tail
}
{ source = source $0 "\n" }
END {
    while ((getline line < helper) > 0) helpers = helpers line "\n"
    close(helper)
    if (helpers == "") exit 1
    replace("return view.extend({load(){", helpers "\nreturn view.extend({load(){")
    for (i = 0; i <= 1; i++) {
        tool = "/usr/sbin/" (i ? "ip6tables" : "iptables")
        old = "fs.stat('" tool "-legacy-save').then(function(){return L.resolveDefault(fs.exec_direct('" tool "-legacy-save'),'');}).catch(function(){return L.resolveDefault(fs.exec_direct('" tool "-save'),'');})"
        replace(old, "readGlXtables(" (i ? "true" : "false") ")")
    }
    replace("checkLegacyRules(ipt4save,ipt6save){if(ipt4save.match(/\\n-A /)||ipt6save.match(/\\n-A /)){",
            "checkLegacyRules(nft,ipt4save,ipt6save){if(shouldWarnGlXtables(nft,ipt4save,ipt6save)){")
    replace("this.checkLegacyRules(ipt,ipt6)", "this.checkLegacyRules(nft,ipt,ipt6)")
    printf "%s", source
}
