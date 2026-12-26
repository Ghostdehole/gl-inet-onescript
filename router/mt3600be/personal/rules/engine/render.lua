-- Adapter for the selected PassWall2 shunt. Keep generated outbounds, never store node IDs.
local json=require('luci.jsonc')
local src=debug and debug.getinfo and debug.getinfo(1,'S').source or ''
local policy=dofile((src:match('^@(.*/)') or '/usr/libexec/routing-rules/engine/')..'runtime.lua').policy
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
    local rows,head,order,sections={}, {}, {}, {}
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
        assert(not rows[id]);rows[id]=r;sections[id]=e;add(order,id)
        local s=node[id]
        assert((s=='_blackhole' and r.action=='reject') or (s=='_direct' and r.outbound=='direct')
            or (s=='_default' and r.outbound==c.route.final)
            or (s:sub(1,1)~='_' and r.outbound and r.outbound~='direct'),'choice mismatch')
    end)
    assert(i==#c.route.rules and rows.CN and rows.CN.outbound=='direct','unexpected shunt layout')
    return head,rows,order,sections
end

-- The upstream generator has already parsed the UCI conditions. Keep those
-- values intact and subtract only stock predicates supplied by the native SRS.
-- For an edited list which removed a published predicate, use the entire
-- edited part instead of silently reintroducing the removed term.
local function local_part(r,section,base,part,fixed)
    local names=part=='names'
    local key=names and 'domain_list' or 'ip_list'
    local stock=base and (names and base.domains or base.ips) or {}
    local function lines(s)
        local out={}
        for term in (s or ''):gmatch('[^\r\n]+') do
            if term:sub(1,1)~='#' then out[term]=true end
        end
        return out
    end
    local actual=lines(section[key])
    local replace=false
    local skip={}
    for _,v in ipairs(stock) do
        if not actual[v] and not fixed and (section.domain_list or section.ip_list) then replace=true end
        local kind,term=v:match('^([%a-]+):(.+)$')
        local field=({domain='domain_suffix',full='domain',regexp='domain_regex'})[kind]
        if kind=='geosite' or kind=='geoip' then
            field='rule_set';term=kind..'-'..term
        elseif kind=='rule-set' then
            field='rule_set';term='rs_'..assert(v:match('/([^/.]+)%.[^/]+$'))
        elseif not field then field=names and 'domain_keyword' or 'ip_cidr';term=v end
        skip[field]=skip[field] or {};skip[field][term]=true
    end
    local rule={}
    local function insert(field,value)
        if replace or not (skip[field] and skip[field][value]) then
            rule[field]=rule[field] or {};add(rule[field],value)
        end
    end
    for _,field in ipairs(names and {'domain','domain_suffix','domain_keyword','domain_regex'} or {'ip_cidr'}) do
        for _,value in ipairs(r[field] or {}) do insert(field,value) end
    end
    if not names and r.ip_is_private then rule.ip_is_private=true end
    local ipsets={}
    for term in pairs(lines(section.ip_list)) do
        if term:match('^rule%-set:') or term:match('^rs:') then
            local filename=term:match('/([^/.]+)%.[^/]+$')
            if filename then ipsets['rs_'..filename]=true end
        end
    end
    for _,t in ipairs(r.rule_set or {}) do
        local ip=t:match('^geoip%-') or ipsets[t]
        if (ip and not names) or (not ip and names) then insert('rule_set',t) end
    end
    return next(rule) and rule or nil,replace
end

local function render(c,cache,opts,recorded,adapter,filters,published)
    local u=require('uci').cursor()
    local g;u:foreach('passwall2','global',function(s) g=g or s end)
    local node=assert(u:get_all('passwall2',g.node))
    assert(node.protocol=='_shunt' and node.type=='sing-box' and node.CN=='_direct')
    assert(g.localhost_proxy~='1' and g.remote_dns_detour=='remote')
    local outs=tagged(c.outbounds)
    assert(outs[c.route.final] and outs[c.route.final].type~='direct' and outs[c.route.final].type~='block','default must proxy')
    local head,rows,order,sections=selector(c,u,node,recorded)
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
            local blocked=policy.family(g,target)
            if blocked then
                local n=copy(m);n.query_type={blocked};n.action='predefined';n.rcode='NOERROR';add(dr,n)
            end
        end
        add(dr,r)
    end
    if #nodes>0 then routeDNS({domain=nodes},'direct') end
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
    local function target(id)
        if policy.direct[id] then return 'direct' end
        if policy.deny(id) then return 'reject' end
        local r=assert(rows[id])
        if r.action=='reject' then return 'reject' end
        assert(r.action=='route');return assert(r.outbound)
    end
    local aliases={['education-direct']='PfEduDirect',['cn-supplement']='PfCnSupplement',['cn-ip']='CN'}
    local builtins={CN={ips={'geoip:cn'}},
        PfEduDirect={domains={'rule-set:local:/usr/share/routing-rules/current/education-direct.srs'}},
        PfCnSupplement={domains={'rule-set:local:/usr/share/routing-rules/current/cn-supplement.srs'}}}
    local supported,covered,plans,local_rules={},{},{},{}
    for _,item in ipairs(prog.order) do
        local id=aliases[item.id] or item.id
        supported[id]=supported[id] or {}
        supported[id][item.part]=item
    end
    local function supported_shape(r)
        for key in pairs(r) do
            assert(({action=true,outbound=true,domain=true,domain_suffix=true,domain_regex=true,
                domain_keyword=true,ip_cidr=true,ip_is_private=true,rule_set=true,network=true})[key],'unsupported selector fields')
        end
        if r.network then
            local a,b=r.network[1],r.network[2]
            assert(#r.network==2 and ((a=='tcp' and b=='udp') or (a=='udp' and b=='tcp')),'custom network filter')
        end
    end
    for _,id in ipairs(order) do
        local r=rows[id];supported_shape(r)
        local base=builtins[id] or (published and published[id])
        local managed=supported[id] or layout.links['sing-box/'..id..'.srs']
        local plan={base=base,replace={}}
        for _,part in ipairs({'names','ranges'}) do
            -- A split-only selector can also have a locally replaced branch.
            local native=managed or layout.links[prefix..'split/'..id..'.'..part..'.srs']
            plan[part],plan.replace[part]=local_part(r,sections[id],native and base,part,policy.direct[id] or policy.deny(id))
        end
        plans[id]=plan
    end
    local function extra(id,part)
        local plan=plans[id];local rule=plan and plan[part]
        if not rule then return end
        for _,t in ipairs(rule.rule_set or {}) do retain(t) end
        local out=target(id)
        local item=supported[id] and (supported[id][part] or supported[id].names or supported[id].ranges)
        local dns
        if part=='names' then
            if out=='reject' then dns='reject'
            elseif out=='direct' and (id=='DirectFront' or policy.direct[id] or item and item.dns=='adg') then dns='direct'
            else dns=dns_for(out) end
        end
        local foreign=id=='WorldFirst' or id=='ProxyFront' or id=='ProviderIP' or
            (item and (item.outbound=='default' or item.outbound=='hy2')) or (not item and id:match('^Pf%w+$'))
        emit(rule,out,dns,foreign)
        add(local_rules,{match=rule,index=#head,out=out,dns=dns,
            quic=foreign and options.block_foreign_quic and out~='direct' and out~='reject'})
        plan[part]=nil;covered[id]=true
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
    -- Use the first late fallback in the executable policy, not merely an
    -- installed SRS. Older snapshots start this block at PfDomainsCn.
    local reviewed=supported['reviewed-world-late']
    local late_anchor=reviewed and reviewed.names and 'reviewed-world-late' or 'PfDomainsCn'
    local function schedule(id,anchor)
        buckets[anchor]=buckets[anchor] or {}
        add(buckets[anchor],id)
    end
    for _,id in ipairs(extras) do
        local s=slots[id]
        if s and id:match('^PfOpt%w+$') and s.before=='PfAdsSafe' and
            #s.choices==1 and s.choices[1]=='reject' and target(id)=='reject' and
            s.file=='sing-box/'..id..'.srs' and layout.links[s.file] then
            schedule(id,'deny')
        elseif late[id] then
            schedule(id,late_anchor)
        elseif s and (s.before=='PfOverseasRegion' or s.before=='hong-kong') then
            schedule(id,s.before)
        else
            schedule(id,'after_ads')
        end
    end
    if buckets[late_anchor] then
        table.sort(buckets[late_anchor],function(a,b) return late[a]<late[b] end)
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
            local plan=plans[id]
            if use and id:match('^Pf%w+$') and not plan.replace[part] then
                local isname=part=='names'
                local names=plan.base and #plan.base.domains>0 or not plan.base and
                    (r.domain or r.domain_suffix or r.domain_regex or r.domain_keyword or r.rule_set)
                if use==split or (isname and names) or (not isname and not names) then
                    local dst=target(id)
                    -- Optional foreign services can match before their parent.
                    -- Their effective proxy exit needs its own scoped UDP guard.
                    emit({rule_set={tag(use)}},dst,isname and (dst=='reject' and 'reject' or dns_for(dst)) or nil,true)
                    covered[id]=true
                end
            end
            extra(id,part)
        end
    end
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
        if id==late_anchor and part=='names' then
            extra('ProxyFront','names');extra('ProviderIP','names')
            for _,key in ipairs(order) do
                if supported[key] and not supported[key].names and key~='CN' then extra(key,'names') end
            end
        end
        if id=='cn-supplement' and part=='names' then extra('CN','names') end
        if id=='PfDomesticRegion' and part=='ranges' then
            add_extras('ranges')
            for _,key in ipairs(order) do
                if (supported[key] and (not supported[key].ranges or policy.direct[key] and key~='CN')) or
                    key=='DirectFront' or key=='WorldFirst' or key=='ProxyFront' then extra(key,'ranges') end
            end
            inserted=true
        end
        if id=='non-mainland' and part=='ranges' then extra('ProviderIP','ranges') end
        local k=aliases[id] or id
        local out=item.outbound
        if out=='hy2' or out=='default' then out=c.route.final end
        local row=rows[k]
        if row then out=target(k) end
        if policy.direct[id] then out='direct' end
        if policy.deny(id) then out='reject' end
        if (id=='rtc-world' or id=='stun-protocol' or id=='stun-turn-ports') and options.reject_foreign_stun then out='reject' end
        local endpoint=encrypted[id]
        if endpoint then out=endpoint=='proxy' and c.route.final or endpoint end
        local skip=(id=='firefox-canary' and not options.firefox_canary)
            or (id:match('^Pf') and not row and u:get('passwall2',k)=='shunt_rules' and not policy.direct[id])
            or (row and plans[k].replace[part])
        if not skip then
            local rule
            if part=='protocol' then assert(item.protocol=='stun');rule={protocol='stun'}
            else
                local t=tag(item.file);assert(have[t]);rule={rule_set={t}}
            end
            local dns
            if part=='names' then
                if out=='reject' then dns='reject'
                elseif out=='direct' and (item.dns=='adg' or id=='dns-public-cn' or policy.direct[id]) then dns='direct'
                else dns=dns_for(out) end
            end
            local foreign=not endpoint and (item.outbound=='default' or item.outbound=='hy2')
            emit(rule,out,dns,foreign and (part=='names' or part=='ranges'))
            if row then covered[k]=true end
        end
        if row and (not policy.direct[k] or k=='CN') then extra(k,part) end
        -- The insertion point remains valid when the base ad rule is off.
        if id=='PfAdsSafe' and part=='names' then
            -- Only the published, locked direct predicates may precede the
            -- protection block. Apply local additions after those checks.
            for _,key in ipairs(order) do
                if policy.direct[key] and key~='CN' and supported[key] then extra(key,'names') end
            end
            add_extras('names','after_ads')
        end
    end
    assert(not next(buckets),'missing optional service insertion point')
    assert(inserted)
    for _,id in ipairs(order) do
        assert(covered[id] and not plans[id].names and not plans[id].ranges,'unassigned selector terms')
    end
    routeDNS({},'remote')
    c.route.rule_set=sets;c.route.rules=head
    c.route.default_domain_resolver={server='remote'}
    c.dns.servers=ds;c.dns.rules=dr;c.dns.final='remote';c.dns.reverse_mapping=true
    -- The installed module expands the primary into a proxy-only Cloudflare, Google and Quad9 chain.
    if not opts or opts.triple_dns~=false then
        dofile(adapter or '/usr/libexec/routing-rules/engine/mt3600be_dns.lua')(c.dns)
    end
    return c,{selected=#order,extras=#extras,bootstrap=#nodes,assets=#paths,local_rules=local_rules}
end
return render
