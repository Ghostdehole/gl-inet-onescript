# Patch the hash-pinned GL copy with BusyBox awk. Each anchor occurs exactly once.
function replace_once(source, before, after,    at) {
    at = index(source, before)
    if (!at) return source
    hits[before]++
    return substr(source, 1, at - 1) after substr(source, at + length(before))
}
BEGIN {
    while ((getline line < helper) > 0) helpers = helpers line "\n"
    close(helper)
    if (!helpers) exit 1
    inject = "const callNetworkDeviceStatus="
    collect = "return!ns.device&&ns.ifname;"
    grid = "return n!='loopback'"
    render = "s.modaltitle=function(section_id){return _('Interfaces')"
    poll = "poll_status(map,networks){let resolveZone="
}
{
    line = replace_once($0, inject, helpers inject)
    line = replace_once(line, collect, "return !isGlCellularIPv6(ns) && !ns.device && ns.ifname;")
    line = replace_once(line, grid, grid " && !isGlCellularIPv6(uci.get('network', n))")
    line = replace_once(line, render, "s.renderContents=renderGlCellularGrid;" render)
    line = replace_once(line, poll, "poll_status(map,networks){updateGlCellularStatus(map, networks);let resolveZone=")
    print line
}
END {
    if (hits[inject] != 1 || hits[collect] != 1 || hits[grid] != 1 || hits[render] != 1 || hits[poll] != 1)
        exit 1
}
