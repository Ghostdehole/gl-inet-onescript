local home='/usr/libexec/routing-rules/engine'
local current='/usr/share/routing-rules/current'
local j=require('luci.jsonc')
-- Both the renderer and the independent verifier enforce these local choices.
-- A legacy shunt may still contain another value. Never rewrite that UCI data.
local policy={
    direct={PfWechat=true,PfLocalDirect=true,PfEducationBistu=true,PfEducationChaoxing=true,
        PfEduDirect=true,PfCnSupplement=true,CN=true,['rtc-cn']=true,['local-net']=true,
        ['education-direct']=true,['cn-supplement']=true,['cn-ip']=true}
}
function policy.deny(id)
    return id=='PfAdsSafe' or id:match('^PfOpt%u%l+%u[%l%d]*$')~=nil
end
function policy.family(cfg,server)
    local key=server=='direct' and 'direct_dns_query_strategy' or 'remote_dns_query_strategy'
    -- Match the pinned PassWall2 ACL defaults if the UCI option is absent.
    local mode=cfg[key] or (server=='direct' and 'UseIP' or 'UseIPv4')
    if mode=='UseIPv4' then return 'AAAA' end
    if mode=='UseIPv6' then return 'A' end
end
local function same(a,b,ignore)
    if type(a)~='table' then return a==b end
    if type(b)~='table' then return false end
    for k,v in pairs(a) do
        if not (ignore and ignore[k]) and not same(v,b[k]) then return false end
    end
    for k in pairs(b) do if not (ignore and ignore[k]) and a[k]==nil then return false end end
    return true
end
-- Two generated tags can name the same unauthenticated loopback bridge.
-- Compare the complete dial settings, including SOCKS version and detour.
function policy.shared_bridge(a,b)
    return a.type=='socks' and a.server=='127.0.0.1' and a.server_port and
        not a.username and not a.password and same(a,b,{tag=true})
end
function policy.node_name(h)
    if type(h)=='string' and #h<254 and h:find('%.') and h:match('^[%w_.-]+$') and
        not h:match('^[%d.]+$') and not h:find('..',1,true) then
        return (h:lower():gsub('%.$',''))
    end
end
function policy.nodes(u)
    local nodes,listed={},{}
    u:foreach('passwall2','nodes',function(n)
        for _,k in ipairs({'address','download_address'}) do
            local h=policy.node_name(n[k])
            if h and not listed[h] then nodes[#nodes+1]=h;listed[h]=true end
        end
    end)
    table.sort(nodes)
    return nodes,listed
end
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
local function eligible(flag,node,strict)
    if flag~='acl_default' and flag~='global' then return false end
    local u=require('uci').cursor()
    local selected
    u:foreach('passwall2','global',function(s)selected=selected or s.node end)
    if strict then assert(selected and selected~='','cannot read default ACL selection') end
    if not selected or (node and node~=selected) then return false end
    local n=u:get_all('passwall2',selected)
    if strict then assert(n,'missing default ACL selection') end
    return n and n.protocol=='_shunt' and n.shunt_group=='CN' and n.type=='sing-box'
end
-- The pinned generator allocates the next free ports. Do not prepare the
-- DNS cache if this ACL was moved away from the supported port assignment.
local function ports(c)
    local rows={}
    for _,r in ipairs(c.inbounds or {}) do
        if r.tag then
            if rows[r.tag] then return false end
            rows[r.tag]=r
        end
    end
    local dns,both,tcp,udp=rows['dns-in'],rows.tproxy,rows.redirect_tcp,rows.tproxy_udp
    if not (dns and dns.type=='direct' and dns.listen=='127.0.0.1' and dns.listen_port==2002 and not dns.network) then return false end
    if both then return not tcp and not udp and both.type=='tproxy' and both.listen_port==2001 and not both.network end
    return tcp and tcp.type=='redirect' and tcp.listen_port==2001 and udp and
        udp.type=='tproxy' and udp.network=='udp' and udp.listen_port==2001 or false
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
-- The two PassWall lists describe the stock UCI predicates, not the native
-- first-match policy. Only compare against the lists bound to this release.
local function published()
    local receipt=assert(read(current..'/release'))..'\n'
    local by_id={}
    for _,name in ipairs({'policy.json','catalog.json'}) do
        local path=current..'/'..name
        local f=assert(io.popen('sha256sum '..path))
        local checksum=(f:read('*l') or ''):match('^(%x+) ')
        f:close()
        local expected=receipt:match('\n(%x+)%s+%d+%s+'..name:gsub('%.','%%.')..'%s')
        assert(checksum and checksum==expected,'changed PassWall rule list')
        for _,entry in ipairs(assert(j.parse(assert(read(path))))) do
            assert(not by_id[entry.id])
            by_id[entry.id]=entry
        end
    end
    return by_id
end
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
    local out,stats=dofile(home..'/render.lua')(config,path,opts,track,nil,parts,published())
    dofile(home..'/verify.lua')(out,path,opts,parts,stats.local_rules)
    return out,stats.local_rules
end
local function test(config,preview,observe,local_rules)
    assert(ports(config),'unexpected default ACL ports')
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
    return dofile(home..'/verify.lua')(config,path,opts,parts,local_rules),state,expires,m.native~=nil,phishing
end
return {eligible=eligible,enabled=enabled,apply=apply,test=test,slot=slot,ports=ports,policy=policy,same=same}
