-- Read only the active JSON, report counts; never print keys or full outbounds.
local json = require("luci.jsonc")
local f = assert(io.open(arg[1] or "/tmp/etc/passwall2/acl/acl_default.json", "r"))
local conf = assert(json.parse(f:read("*a"))); f:close()
local dns, servers, outbounds = assert(conf.dns), {}, {}
for _,s in ipairs(dns.servers) do assert(not servers[s.tag]); servers[s.tag] = s end
for _,o in ipairs(conf.outbounds) do outbounds[o.tag] = o end
local direct = assert(servers.direct, "missing direct DNS")
assert(direct.server == "127.0.0.1" or direct.server == "::1", "direct DNS must point to local ADG")
assert(direct.detour == nil or direct.detour == "direct", "wrong direct DNS detour")
assert(dns.final == "remote", "unknown-domain DNS should use remote")
local groups, group_count = {}, 0
for _,primary in ipairs(dns.servers) do
    if primary.server == "1.1.1.1" and primary.type == "https" then
        local outbound = assert(outbounds[primary.detour], "missing proxy outbound")
        assert(outbound.type ~= "direct" and outbound.type ~= "block", "remote DNS uses a direct or blocked outbound")
        local g = assert(servers["mt3600be-google-"..primary.tag], "Google fallback missing")
        local q = assert(servers["mt3600be-quad9-"..primary.tag], "Quad9 fallback missing")
        assert(g.detour == primary.detour and q.detour == primary.detour, "fallback detour diverges")
        assert(g.type == "https" and g.server == "8.8.8.8" and g.server_port == 443 and g.path == "/dns-query")
        assert(q.type == "tls" and q.server == "9.9.9.9" and q.server_port == 853)
        assert(g.tls.enabled and g.tls.server_name == "dns.google" and not g.tls.insecure)
        assert(q.tls.enabled and q.tls.server_name == "dns.quad9.net" and not q.tls.insecure)
        groups[primary.tag] = {g.tag, q.tag}
        group_count = group_count + 1
    end
end
assert(groups.remote, "missing global DNS group")
local rule_count, direct_rules, touched = 0, 0, {}
local function same(a,b)
    if type(a)~="table" or type(b)~="table" then return a==b end
    for k,v in pairs(a) do if not same(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
local function predicates(rule)
    local t={}
    for k,v in pairs(rule) do
        if k~="action" and k~="tag" and k~="server" and k~="timeout" then t[k]=v end
    end
    return t
end
local i = 1
while i <= #dns.rules do
    local r = dns.rules[i]
    if groups[r.server] then
        local pair = groups[r.server]
        for n = 0, 1 do
            local e = dns.rules[i + 3*n]
            assert(same(predicates(e),predicates(r)), "mismatched DNS evaluate conditions at rule "..i)
            local timeout = n == 0 and "2s" or "4s"
            assert(e.action == "evaluate" and e.server == (n == 0 and r.server or pair[1]) and e.timeout == timeout)
            for ncode,code in ipairs({"NOERROR","NXDOMAIN"}) do
                local response = dns.rules[i + 3*n + ncode]
                assert(response.action == "respond" and response.match_response == e.tag and response.response_rcode == code)
            end
        end
        local last = dns.rules[i+6]
        assert(same(predicates(last),predicates(r)), "mismatched final DNS conditions at rule "..i)
        assert((last.action == "route" or last.action == nil) and last.server == pair[2] and last.timeout == "3s")
        touched[r.server] = true
        rule_count = rule_count + 1
        i = i + 7
    else
        if r.server == "direct" then direct_rules = direct_rules + 1 end
        assert(not (r.server and r.server:match("^mt3600be%-")), "stray fallback")
        i = i + 1
    end
end
assert(rule_count > 0 and direct_rules > 0, "missing direct or remote rule")
for tag in pairs(groups) do assert(touched[tag], "unused fallback group") end
print(("verified %d proxy DNS groups, %d priority chains, %d direct DNS rules; direct DNS port %d"):format(group_count,rule_count,direct_rules,direct.server_port or 53))
