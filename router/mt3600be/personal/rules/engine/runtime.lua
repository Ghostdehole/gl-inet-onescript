local home='/usr/libexec/routing-rules/engine'
local current='/usr/share/routing-rules/current'
local j=require('luci.jsonc')
local function read(p)
    local f=io.open(p,'rb');if not f then return end
    local s=f:read('*a');f:close();return s
end
local function slot()
    local s=read(current..'/active-slot')
    if not s then
        if not read(current..'/release') then return end
        local tag = dofile(home..'/settings.lua').tag(current..'/release')
        local known = read('/etc/mt3600be-routing/legacy-releases') or ''
        if tag and ('\n'..known):find('\n'..tag..'\n',1,true) then return end
        error('Missing native slot')
    end
    local id=s:match('^([ab])\n$');assert(id,'invalid native slot');return id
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
    local a=assert(io.popen(home..'/pack.sh cache '..current..'/release '..current..'/slot-'..id))
    local value=a:read('*a'):gsub('%s+$','');a:close()
    local key=value:match('^/tmp/routing%-rules%-cache/([a-f0-9]+)$')
    assert(key and #key==64,'cannot prepare verified native cache')
    return value
end
local function options()return dofile(home..'/settings.lua').load()end
local function filters(opts,validate,observed,seen_phishing)
    local info={status='off',count=0}
    if not opts.balanced_filter and not opts.phishing_active then return {},'off',nil,info end
    local pack=current..'/slot-'..assert(slot())
    local feed=assert(j.parse(assert(read(pack..'/index.json'))))
    local m=dofile(home..'/filters.lua')
    m.key(feed)
    local parts={}
    local function append(profile,seen)
        local dir='/usr/share/routing-rules/'..profile..'/'..feed.feed_tag
        if validate then
            local h=assert(io.popen(home..'/pack.sh '..profile..'-local '..current..'/release '..pack))
            local value=h:read('*l');h:close()
            assert(value==dir or value=='absent','invalid optional filters')
            if value=='absent' then return 'absent',nil,0 end
        elseif not read(dir..'/index.json') then return 'absent',nil,0 end
        local rows,status,expires,count=m.selected(dir,feed,seen,profile)
        for _,item in ipairs(rows) do parts[#parts+1]=item end
        return status,expires,#rows>0 and count or 0
    end
    local status,expires='off'
    if opts.balanced_filter then status,expires=append('filters',observed) end
    if opts.phishing_active then
        info.status,info.expires,info.count=append('phishing',seen_phishing)
    end
    return parts,status,expires,info
end
local function apply(config,track,preview)
    local path=cache()
    local opts=preview or options()
    local parts=filters(opts,true)
    local out=dofile(home..'/render.lua')(config,path,opts,track,nil,parts)
    dofile(home..'/verify.lua')(out,path,opts,parts)
    return out
end
local function test(config,preview,observe)
    local id=assert(slot())
    local dir=current..'/slot-'..id
    local m=assert(j.parse(assert(read(dir..'/router-manifest.json') or read(dir..'/manifest-v2.json'))))
    local key=m.router.sha256
    assert(#key==64 and key:match('^[0-9a-f]+$'))
    local path='/tmp/routing-rules-cache/'..key
    assert(m.canonical_tag==read(current..'/release'):match('^[^\r\n]+'))
    local opts=preview or options()
    local observed,seen_phishing
    if observe and (opts.balanced_filter or opts.phishing_active) then
        seen_phishing=false
        for _,part in ipairs(config.route.rule_set) do
            if part.tag=='rrfilter.balanced-combined-001' then observed=true end
            if part.tag=='rrfilter.cn-app-lite-001' then observed=false end
            if part.tag=='rrfilter.phishing-active-001' then seen_phishing=true end
        end
    end
    local parts,state,expires,phishing=filters(opts,false,observed,seen_phishing)
    return dofile(home..'/verify.lua')(config,path,opts,parts),state,expires,m.native~=nil,phishing
end
return {eligible=eligible,enabled=enabled,apply=apply,test=test,slot=slot}
