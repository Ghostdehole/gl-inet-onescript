-- Parse every binary set with the installed core. No listeners, no real endpoints, no traffic.
local j=require('luci.jsonc')
local function read(p)local f=assert(io.open(p,'rb'));local s=f:read('*a');f:close();return assert(j.parse(s))end
local cache=arg[1];local l=read(cache..'/layout.json')
local function path(p)return cache..'/objects/'..assert(l.links[p])end
local cfg=read(path(l.links['sing-box.json'] and 'sing-box.json' or 'v2/sing-box.json'))
assert(cfg.dns.final=='remote' and cfg.route.final=='proxy' and #cfg.route.rules>130)
local used={}
for _,r in ipairs(cfg.route.rule_set)do
    assert(r.type=='local' and r.format=='binary')
    used[r.path]=true;r.path=path(r.path)
end
for p,d in pairs(l.links)do
    if p:match('%.srs$') and not used[p] then
        table.insert(cfg.route.rule_set,{tag='extra.'..p,type='local',format='binary',path=path(p)})
    end
end
assert(#cfg.route.rule_set>=1100)
local function bridge(tag) return {type='socks',server='127.0.0.1',server_port=26356,tag=tag} end
cfg.outbounds={{type='direct',tag='direct'},bridge('proxy'),bridge('hy2')}
print(j.stringify(cfg))
