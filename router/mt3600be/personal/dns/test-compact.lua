local compact=dofile(arg[1])
local function r(key, names, server)
    return {action="route",[key]=names,server=server or "remote",disable_cache=false}
end
local function b(names)
    return {action="predefined",query_type={"AAAA"},rcode="NOERROR",rule_set=names}
end
local distinct={"a","b"}
local z=compact({b(distinct),r("rule_set",distinct),b({"b","c"}),r("rule_set",{"b","c"}),b({"d"}),r("rule_set",{"d"},"youtube"),
    r("domain",{"one"}),r("domain",{"two"}),r("domain_suffix",{"test"}),{action="route",server="remote"}})
assert(#z==7 and #distinct==2)
assert(table.concat(z[1].rule_set,",")=="a,b,c" and table.concat(z[2].rule_set,",")=="a,b,c" and z[1].rule_set~=z[2].rule_set)
assert(z[4].server=="youtube" and table.concat(z[5].domain,",")=="one,two")
local a=r("rule_set",{"a"});a.invert=true
local m=r("rule_set",{"b"});m.domain={"two"}
local g=r("rule_set",{"b"});g.rewrite_ttl=60
local other=r("rule_set",{"b"});other.query_type={"A"}
assert(#compact({a,r("rule_set",{"b"}),m,r("rule_set",{"c"}),g,r("rule_set",{"d"}),other,r("rule_set",{"e"})})==8)
assert(#compact({b({"a"}),r("rule_set",{"b"}),b({"c"}),r("rule_set",{"c"})})==4)
assert(#compact({r("rule_set",{"a"}),{action="reject"},r("rule_set",{"b"})})==3)
print("adjacency, OR, paired address-family policy, aliasing, overrides, barriers and fallback verified")
