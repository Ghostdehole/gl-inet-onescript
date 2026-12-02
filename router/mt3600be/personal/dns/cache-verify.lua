local json=require("luci.jsonc")
local f=assert(io.open(arg[1] or "/tmp/etc/passwall2/acl/acl_default.json"));local a=assert(json.parse(f:read("*a")));f:close()
local d=a.dns
assert(d.final=="remote" and not d.disable_cache and not d.disable_expire and not d.client_subnet)
assert(not d.optimistic or d.optimistic.enabled==false)
assert(not a.experimental or not a.experimental.cache_file or not a.experimental.cache_file.store_dns)
for _,s in ipairs(d.servers) do assert(s.type~="fakeip") end
local n=#d.rules;local last={d.rules[n-6],d.rules[n-3],d.rules[n]}
for i,r in ipairs(last) do
    assert(r.server==({"remote","mt3600be-google-remote","mt3600be-quad9-remote"})[i])
    assert(not r.disable_cache and r.rewrite_ttl==nil,"unclassified still disables caching or overrides upstream TTL")
    for k in pairs(r) do assert(k=="server" or k=="tag" or k=="action" or k=="timeout") end
end
local count=0
for i=1,n-7 do if d.rules[i].rewrite_ttl==30 then count=count+1 end end
assert(count>0,"other platform overrides unexpectedly disappeared")
print(("Tail uses three resolver-specific caches, natural expiry, RAM. %d other actions still set TTL 30."):format(count))
