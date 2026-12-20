-- Adapter for the selected PassWall2 shunt. Keep generated outbounds, never store node IDs.
local json=require('luci.jsonc')
local function read(p)
    local f=assert(io.open(p,'rb')); local s=f:read('*a');f:close();return s
end
local function jsonfile(p)return assert(json.parse(read(p))) end
local function copy(o)
    if type(o)~='table' then return o end
    local t={}; for k,v in pairs(o) do t[k]=copy(v) end; return t
end
local function add(a,v) a[#a+1]=v end
local function tagged(a)
    local t={};for _,o in ipairs(a) do assert(o.tag and not t[o.tag]); t[o.tag]=o end;return t
end
local function isnode(h)
    return type(h)=='string' and #h<254 and h:find('%.') and h:match('^[%w_.-]+$') and
        not h:match('^[%d.]+$') and not h:find('..',1,true)
end
local function selector(c,u,node,recorded)
    local rows,head,order={}, {}, {}
    for _,r in ipairs(c.route.rules) do
        if r.action=='hijack-dns' or r.action=='sniff' then add(head,copy(r)) else break end
    end
    assert(#head>=2 and #head<=8 and head[1].action=='hijack-dns','unexpected shunt prefix')
    local i=#head
    u:foreach('passwall2','shunt_rules',function(e)
        local id=e['.name']
        if node.shunt_group~=e.group or not node[id] or node[id]=='' or not e.remarks then return end
        i=i+1
        local r=assert(c.route.rules[i],'missing shunt')
        if recorded then assert(recorded[id]==r,'unexpected generator order') end
        assert(not rows[id]);rows[id]=r;add(order,id)
        local s=node[id]
        assert((s=='_blackhole' and r.action=='reject') or (s=='_direct' and r.outbound=='direct')
            or (s=='_default' and r.outbound==c.route.final)
            or (s:sub(1,1)~='_' and r.outbound and r.outbound~='direct'),'choice mismatch')
    end)
    assert(i==#c.route.rules and #order>50,'unexpected shunt layout')
    return head,rows,order
end

local function render(c,cache,opts,recorded,adapter,filters)
    local u=require('uci').cursor()
    local g;u:foreach('passwall2','global',function(s) g=g or s end)
    local node=assert(u:get_all('passwall2',g.node))
    assert(node.protocol=='_shunt' and node.type=='sing-box' and node.CN=='_direct')
    assert(g.localhost_proxy~='1' and g.remote_dns_detour=='remote')
    local outs=tagged(c.outbounds)
    assert(outs[c.route.final] and outs[c.route.final].type~='direct','default must proxy')
    local head,rows,order=selector(c,u,node,recorded)
    local layout=jsonfile(cache..'/layout.json')
    local function file(k) return cache..'/objects/'..assert(layout.links[k],'missing asset') end
    local prefix=layout.links['policy.json'] and '' or 'v2/'
    local prog=jsonfile(file(prefix..'policy.json'))
    assert(prog.schema==2 and prog.scope=='forwarded-clients' and prog.dns_final=='remote' and prog.final=='default')
    -- The local model owns the endpoint decisions. The signed feed supplies
    -- only their predicates and positions, never an implicit direct route.
    local options=assert(opts)
    local encrypted={
        ['dns-public-cn']=assert(opts.encrypted_dns_cn),
        ['dns-public-world']=assert(opts.encrypted_dns_world),
        ['dot-doq']=assert(opts.encrypted_dns_853)
    }
    for id,value in pairs(encrypted) do
        assert(value=='proxy' or value=='reject' or (id=='dns-public-cn' and value=='direct'),
            'invalid encrypted DNS action')
    end
    local have,sets,paths={},{},{}
    for path in pairs(layout.links) do
        if path:match('%.srs$') then add(paths,path) end
    end
    table.sort(paths)
    local function tag(p)
        return 'rr2.'..p:gsub('^sing%-box/','group/'):gsub('^v2/',''):gsub('/','.'):gsub('%.srs$','')
    end
    local function register(t,f)
        assert(not have[t]);have[t]=true;add(sets,{type='local',tag=t,format='binary',path=f})
    end
    for _,p in ipairs(paths) do register(tag(p),file(p)) end
    assert(#paths>=1100,'incomplete package')
    local original=tagged(c.route.rule_set or {})
    local function retain(t)
        if have[t] then return end
        local r=assert(original[t]);assert(r.type=='local' and r.format=='binary')
        -- Stock PassWall2 names a local cache path even when its DAT directory
        -- is empty. Resolve by authenticated label only, never by cache content.
        local key=r.path:match('^/tmp/etc/passwall2_tmp/singbox_srss/([^/]+)%.srs$')
        if layout.selectors and key then
            assert(t==key,'ambiguous Geo tag')
            register(t,cache..'/objects/'..assert(layout.selectors[key:lower()],'unknown native selector'))
        else
            assert(not layout.selectors or not t:match('^geo%w+%-'),'unexpected Geo reference')
            register(t,r.path)
        end
    end
    local orig_dns=tagged(c.dns.servers)
    local remote=orig_dns.remote;local adg=orig_dns.direct
    assert(adg and adg.type=='udp' and adg.server=='127.0.0.1' and adg.server_port==3053)
    assert(remote and remote.type=='https' and remote.server=='1.1.1.1' and remote.detour==c.route.final)
    local ds={copy(adg),copy(remote)}
    local dr={};local via={[c.route.final]='remote'}
    local function dns_for(out)
        if via[out] then return via[out] end
        local o=assert(outs[out],'unknown outbound')
        if o.type=='direct' then return 'remote' end
        -- Reuse the resolver group on identical local SOCKS bridges only.
        if o.type=='socks' and o.server=='127.0.0.1' then
            for name,t in pairs(via) do
                local a=outs[name]
                if a.type==o.type and a.server==o.server and a.server_port==o.server_port and
                    not a.username and not o.username then via[out]=t;return t end
            end
        end
        local q=copy(remote);q.tag='rr2-remote-'..#ds;q.detour=out
        via[out]=q.tag;add(ds,q);return q.tag
    end
    local nodes,listed={},{}
    u:foreach('passwall2','nodes',function(n)
        for _,k in ipairs({'address','download_address'}) do
            local h=n[k]
            if isnode(h) then
                h=h:lower():gsub('%.$','')
                if not listed[h] then add(nodes,h);listed[h]=true end
            end
        end
    end)
    table.sort(nodes)
    if #nodes>0 then add(dr,{action='route',domain=nodes,server='direct'}) end
    for _,o in ipairs(c.outbounds) do
        if isnode(o.server) then
            assert(listed[o.server:lower():gsub('%.$','')],'unenrolled node resolver')
            o.domain_resolver={server='direct'}
        elseif o.domain_resolver and type(o.domain_resolver)=='table' and o.domain_resolver.server=='local' then
            o.domain_resolver={server='remote'}
        end
    end
    local function routeDNS(m,target)
        local r=copy(m)
        if target=='reject' then
            r.action='predefined';r.rcode='NXDOMAIN'
        else
            r.action='route';r.server=target
            if target~='direct' and g.remote_dns_query_strategy=='UseIPv4' then
                local n=copy(m);n.query_type={'AAAA'};n.action='predefined';n.rcode='NOERROR';add(dr,n)
            end
        end
        add(dr,r)
    end
    local function emit(rule,out,dns,quic)
        if dns then routeDNS(rule,dns) end
        if options.block_foreign_quic and quic and out~='direct' and out~='reject' then
            local q=copy(rule);q.action='reject';q.network='udp';q.port=443;add(head,q)
        end
        local r=copy(rule)
        if out=='reject' then r.action='reject'
        else
            r.action='route';r.outbound=out
            assert(outs[out],'missing outbound')
        end
        add(head,r)
    end
    local function target(r)
        if r.action=='reject' then return 'reject' end
        assert(r.action=='route');return assert(r.outbound)
    end
    local aliases={['education-direct']='PfEduDirect',['cn-supplement']='PfCnSupplement',['cn-ip']='CN'}
    local supported,covered={},{}
    for _,item in ipairs(prog.order) do supported[aliases[item.id] or item.id]=true end
    local function supported_shape(r)
        for key in pairs(r) do
            assert(({action=true,outbound=true,domain=true,domain_suffix=true,domain_regex=true,
                domain_keyword=true,ip_cidr=true,rule_set=true,network=true})[key],'unsupported selector fields')
        end
        if r.network then assert(#r.network==2 and r.network[1]~=r.network[2],'custom network filter') end
    end
    local function extra(id,part)
        local r=rows[id];if not r then return end
        supported_shape(r);covered[id]=true
        local rule={};local rss={}
        local names=part=='names'
        if names then
            for _,k in ipairs({'domain','domain_suffix','domain_keyword','domain_regex'}) do rule[k]=r[k] end
        else rule.ip_cidr=r.ip_cidr end
        for _,t in ipairs(r.rule_set or {}) do
            local isgeo=t:match('^geoip%-')
            if isgeo and not names or (not isgeo and names) then retain(t);add(rss,t) end
        end
        if #rss>0 then rule.rule_set=rss end
        if not next(rule) then return end
        local out=target(r)
        local dns
        if names then
            if out=='reject' then dns='reject'
            elseif out=='direct' and (id=='DirectFront' or id=='CN') then dns='direct'
            else dns=dns_for(out) end
        end
        -- Legacy foreign first-match sets must respect the same opt-in UDP/443 rule as the native sets.
        emit(rule,out,dns,id=='WorldFirst' or id=='ProxyFront' or id=='ProviderIP')
    end
    local legacy={WorldFirst=true,DirectFront=true,ProxyFront=true,ProviderIP=true,CN=true}
    local extras={}
    for _,id in ipairs(order) do if not supported[id] and not legacy[id] then add(extras,id) end end
    -- Only authenticated, deny-only controls may precede the protection
    -- block. An ordinary service can include a whole registry or CDN.
    local slots,buckets={},{}
    for _,s in ipairs(prog.optional_slots or {}) do
        if s.part=='names' then slots[s.id]=s end
    end
    local late={}
    -- Offline recovery may still point to a package predating this field.
    -- These are selector IDs only. No domain data is maintained here.
    local previous={'PfActivisionBlizzard','PfNvidia','PfSony','PfAlphabet','PfFastly','PfAkamai','PfGoogleRegistryTld'}
    for i,id in ipairs((prog.router or {}).late_services or previous) do late[id]=i end
    local function schedule(id,anchor)
        buckets[anchor]=buckets[anchor] or {}
        add(buckets[anchor],id)
    end
    for _,id in ipairs(extras) do
        local s=slots[id]
        if s and id:match('^PfOpt%w+$') and s.before=='PfAdsSafe' and
            #s.choices==1 and s.choices[1]=='reject' and target(rows[id])=='reject' and
            s.file=='sing-box/'..id..'.srs' and layout.links[s.file] then
            schedule(id,'deny')
        elseif late[id] then
            schedule(id,'PfDomainsCn')
        elseif s and (s.before=='PfOverseasRegion' or s.before=='hong-kong') then
            schedule(id,s.before)
        else
            schedule(id,'after_ads')
        end
    end
    if buckets.PfDomainsCn then
        table.sort(buckets.PfDomainsCn,function(a,b) return late[a]<late[b] end)
    end
    local function add_extras(part,anchor)
        local list=extras
        if anchor then
            list=buckets[anchor] or {}
            buckets[anchor]=nil
        end
        for _,id in ipairs(list) do
            local r=rows[id]
            local p='sing-box/'..id..'.srs'
            local split=prefix..'split/'..id..'.'..part..'.srs'
            local use=layout.links[split] and split or layout.links[p] and p
            if use and id:match('^Pf%w+$') then
                supported_shape(r);covered[id]=true
                local isname=part=='names'
                if use==split or (isname and (r.domain or r.domain_suffix or r.domain_regex or r.domain_keyword or r.rule_set)) or
                    (not isname and r.ip_cidr and not (r.domain or r.domain_suffix or r.domain_regex or r.domain_keyword)) then
                    local dst=target(r)
                    emit({rule_set={tag(use)}},dst,isname and (dst=='reject' and 'reject' or dns_for(dst)) or nil,
                        slots[id]~=nil and (anchor=='PfOverseasRegion' or anchor=='hong-kong'))
                end
            else extra(id,part) end
        end
    end
    local protected={PfWechat=true,['rtc-cn']=true,['local-net']=true}
    local blocks,guarded,guards={},{},{}
    if opts and (opts.balanced_filter or opts.phishing_active) then
        for _,part in ipairs(assert(filters)) do
            register(part.tag,part.path)
            add(part.guard and guards or part.guarded and guarded or blocks,part.tag)
        end
    end
    local inserted=false
    for i,item in ipairs(prog.order) do
        local id,part=item.id,item.part
        assert(i==item.priority)
        if part=='names' and buckets[id] then add_extras('names',id) end
        if id=='PfAdsSafe' and part=='names' then
            add_extras('names','deny')
            if #blocks>0 then emit({rule_set=blocks},'reject','reject',false) end
            assert((#guarded>0)==(#guards>0))
            if #guarded>0 then
                emit({type='logical',mode='and',rules={{rule_set=guarded},
                    {rule_set=guards,invert=true}}},'reject','reject',false)
            end
            if options.extra_ads then emit({rule_set={tag('sing-box/ads-cn-extra.srs')}},'reject','reject',false) end
        end
        if id=='microsoft-download-cn' then extra('WorldFirst','names') end
        if id=='PfFigma' and part=='names' then extra('DirectFront','names') end
        if id=='PfDomainsCn' then extra('ProxyFront','names') end
        if id=='cn-supplement' and part=='names' then extra('CN','names') end
        if id=='PfDomesticRegion' and part=='ranges' then
            add_extras('ranges');extra('DirectFront','ranges');inserted=true
        end
        if id=='non-mainland' and part=='ranges' then extra('ProviderIP','ranges') end
        local k=aliases[id] or id
        local out=item.outbound
        if out=='hy2' or out=='default' then out=c.route.final end
        local row=rows[k]
        if row then
            supported_shape(row);covered[k]=true;out=target(row)
        end
        if protected[id] then out='direct' end
        if (id=='rtc-world' or id=='stun-protocol' or id=='stun-turn-ports') and options.reject_foreign_stun then out='reject' end
        local policy=encrypted[id]
        if policy then out=policy=='proxy' and c.route.final or policy end
        local skip=(id=='firefox-canary' and not options.firefox_canary)
            or (id:match('^Pf') and not row and u:get('passwall2',k)=='shunt_rules' and not protected[id]
                and id~='PfEducationChaoxing' and id~='PfEducationBistu')
        if not skip then
            local rule
            if part=='protocol' then assert(item.protocol=='stun');rule={protocol='stun'}
            else
                local t=tag(item.file);assert(have[t]);rule={rule_set={t}}
            end
            local dns
            if part=='names' then
                if out=='reject' then dns='reject'
                elseif out=='direct' and (item.dns=='adg' or id=='dns-public-cn') then dns='direct'
                else dns=dns_for(out) end
            end
            local foreign=not policy and (item.outbound=='default' or item.outbound=='hy2')
            emit(rule,out,dns,foreign and (part=='names' or part=='ranges'))
        end
        -- The insertion point remains valid when the base ad rule is off.
        if id=='PfAdsSafe' and part=='names' then add_extras('names','after_ads') end
    end
    assert(not next(buckets),'missing optional service insertion point')
    assert(inserted)
    for _,id in ipairs(order) do assert(covered[id],'unassigned selector') end
    routeDNS({},'remote')
    c.route.rule_set=sets;c.route.rules=head
    c.route.default_domain_resolver={server='remote'}
    c.dns.servers=ds;c.dns.rules=dr;c.dns.final='remote';c.dns.reverse_mapping=true
    -- The installed module expands the primary into a proxy-only Cloudflare, Google and Quad9 chain.
    if not opts or opts.triple_dns~=false then
        dofile(adapter or '/usr/libexec/routing-rules/engine/mt3600be_dns.lua')(c.dns)
    end
    return c,{selected=#order,extras=#extras,bootstrap=#nodes,assets=#paths}
end
return render
