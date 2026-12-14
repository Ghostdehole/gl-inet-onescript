local home='/usr/libexec/routing-rules/v2'
local current='/usr/share/routing-rules/current'
local j=require('luci.jsonc')
local function read(p)
    local f=io.open(p,'rb');if not f then return end
    local s=f:read('*a');f:close();return s
end
local function slot()
    local s=read(current..'/v2-slot')
    if not s then
        if not read(current..'/release') then return end
        local tag = dofile(home..'/settings.lua').tag(current..'/release')
        local known = read('/etc/mt3600be-routing/legacy-releases') or ''
        if tag and ('\n'..known):find('\n'..tag..'\n',1,true) then return end
        error('Missing V2 slot')
    end
    local id=s:match('^([ab])\n$');assert(id,'invalid V2 slot');return id
end
local function eligible(flag,node)
    if flag~='acl_default' and flag~='global' then return false end
    local u=require('uci').cursor()
    local selected
    u:foreach('passwall2','global',function(s)selected=selected or s.node end)
    if not selected or (node and node~=selected) then return false end
    local n=u:get_all('passwall2',selected)
    return n and n.protocol=='_shunt' and n.shunt_group=='CN' and n.type=='sing-box'
end
local function enabled(flag,node)
    return eligible(flag,node) and slot()~=nil
end
local function cache()
    local id=assert(slot())
    local a=assert(io.popen(home..'/pack.sh cache '..current..'/release '..current..'/v2-'..id))
    local value=a:read('*a'):gsub('%s+$','');a:close()
    local key=value:match('^/tmp/routing%-rules%-v2/([a-f0-9]+)$')
    assert(key and #key==64,'cannot prepare verified V2 cache')
    return value
end
local function options()return dofile(home..'/settings.lua').load()end
local function apply(config,track,preview)
    local path=cache()
    local opts=preview or options()
    local out=dofile(home..'/render.lua')(config,path,opts,track)
    dofile(home..'/verify.lua')(out,path,opts)
    return out
end
local function test(config,preview)
    local id=assert(slot())
    local m=assert(j.parse(assert(read(current..'/v2-'..id..'/manifest-v2.json'))))
    local key=m.router.sha256
    assert(#key==64 and key:match('^[0-9a-f]+$'))
    local path='/tmp/routing-rules-v2/'..key
    assert(m.canonical_tag==read(current..'/release'):match('^[^\r\n]+'))
    return dofile(home..'/verify.lua')(config,path,preview or options())
end
return {eligible=eligible,enabled=enabled,apply=apply,test=test,slot=slot}
