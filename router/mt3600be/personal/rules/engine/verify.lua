-- Check activation and the route/DNS invariants from the committed canonical pair.
local j=require('luci.jsonc')
local src=debug and debug.getinfo and debug.getinfo(1,'S').source or ''
local runtime=dofile((src:match('^@(.*/)') or '/usr/libexec/routing-rules/engine/')..'runtime.lua')
local policy,same=runtime.policy,runtime.same
local function read(p)local f=assert(io.open(p,'rb'));local s=f:read('*a');f:close();return s end
local function object(p)return assert(j.parse(read(p)))end
local function all(t)
    local a={};for _,r in ipairs(t)do assert(r.tag and not a[r.tag]);a[r.tag]=r end;return a
end

-- Check complete fallback blocks after compaction. Merely finding three resolver
-- addresses does not prove that a failed query stays on its original detour.
local function check_chain(rows,servers,triple,cfg)
    local ignore={action=true,server=true,tag=true,timeout=true}
    local family_ignore={action=true,server=true,tag=true,timeout=true,query_type=true,rcode=true}
    local seen={}
    local function pair(i,server,timeout)
        local r=rows[i]
        assert(r.action=='evaluate' and r.server==server and r.timeout==timeout and
            type(r.tag)=='string' and #r.tag>0 and not seen[r.tag],'invalid DNS evaluation')
        seen[r.tag]=true
        for n,code in ipairs({'NOERROR','NXDOMAIN'}) do
            assert(same(rows[i+n],{action='respond',match_response=r.tag,response_rcode=code}),
                'invalid DNS response handling')
        end
    end
    local i=1
    while i<=#rows do
        local r=rows[i]
        local block
        if r.action=='predefined' and r.rcode=='NOERROR' then
            block=r;i=i+1;r=assert(rows[i],'orphan DNS family restriction')
        end
        local family=r.server and policy.family(cfg,r.server)
        if family then
            assert(block and not block.answer and not block.server and not block.tag and not block.timeout
                and not r.query_type and same(block.query_type,{family}) and same(block,r,family_ignore),
                'DNS family restriction missing or changed')
        else assert(not block,'unexpected DNS family restriction') end
        if r.server and r.server~='direct' then
            local s=servers[r.server]
            assert(s.server=='1.1.1.1' and s.type=='https' and s.path=='/dns-query'
                and (s.server_port or 443)==443,'unexpected primary DNS')
            if triple then
                local g,q='mt3600be-google-'..r.server,'mt3600be-quad9-'..r.server
                local a,b=servers[g],servers[q]
                assert(a.server=='8.8.8.8' and a.type=='https' and a.server_port==443 and a.path=='/dns-query'
                    and b.server=='9.9.9.9' and b.type=='tls' and b.server_port==853
                    and a.detour==s.detour and b.detour==s.detour,'unexpected DNS fallback')
                pair(i,r.server,'2s')
                pair(i+3,g,'4s')
                local last=rows[i+6]
                assert(last.action=='route' and last.server==q and last.timeout=='3s'
                    and same(r,rows[i+3],ignore) and same(r,last,ignore),'DNS fallback scope changed')
                i=i+6
            else assert(r.action=='route','unexpected single DNS action') end
            assert(same(r,{},ignore)==(i==#rows),'misplaced DNS default')
            if i==#rows then assert(r.server=='remote','wrong default DNS exit') end
        else
            assert((r.action=='predefined' and r.rcode=='NXDOMAIN') or
                (r.action=='route' and r.server=='direct'),'orphan DNS action')
        end
        i=i+1
    end
end

local function tag_for(p)
    return 'rr2.'..p:gsub('^sing%-box/','group/'):gsub('^v2/',''):gsub('/','.'):gsub('%.srs$','')
end
-- Check the per-part rendering plan before activation. DNS compaction may
-- combine adjacent positive lists with the same action into a single row.
local function check_local(c,expected)
    local route_ignore={action=true,outbound=true}
    local dns_ignore={action=true,server=true,tag=true,timeout=true,rcode=true}
    local function matches_dns(row,entry)
        if entry.dns=='reject' then
            if row.action~='predefined' or row.rcode~='NXDOMAIN' then return false end
        elseif row.server~=entry.dns then return false end
        if same(row,entry.match,dns_ignore) then return true end
        local field,values=next(entry.match)
        if next(entry.match,field) or type(row[field])~='table' then return false end
        for key in pairs(row) do if not dns_ignore[key] and key~=field then return false end end
        local present={}
        for _,value in ipairs(row[field]) do present[value]=true end
        for _,value in ipairs(values) do if not present[value] then return false end end
        return true
    end
    local i=1
    for _,entry in ipairs(expected or {}) do
        local row=assert(c.route.rules[entry.index])
        assert(same(row,entry.match,route_ignore) and
            ((entry.out=='reject' and row.action=='reject') or (row.action=='route' and row.outbound==entry.out)),
            'local route changed')
        if entry.quic then
            local prev=c.route.rules[entry.index-1]
            assert(prev.action=='reject' and prev.network=='udp' and prev.port==443,'local UDP guard missing')
        end
        if entry.dns then
            while c.dns.rules[i] and not matches_dns(c.dns.rules[i],entry) do i=i+1 end
            assert(c.dns.rules[i],'local DNS condition missing')
        end
    end
end
local function check(c,cache,options,filters,local_rules)
    local layout=object(cache..'/layout.json')
    local opts=assert(options)
    local triple=opts.triple_dns
    local cn_mode,world_mode,other=opts.encrypted_dns_cn,opts.encrypted_dns_world,opts.encrypted_dns_853
    assert(cn_mode=='direct' or cn_mode=='proxy' or cn_mode=='reject')
    assert(world_mode=='proxy' or world_mode=='reject')
    assert(other=='proxy' or other=='reject')
    local refs=all(c.route.rule_set)
    if layout.selectors then
        for k,v in pairs(refs) do
            assert(not (v.path or ''):find('/singbox_srss/',1,true),'unverified generated rule')
            if k:match('^geo%w+%-') then
                assert(v.type=='local' and v.format=='binary' and
                    v.path==cache..'/objects/'..assert(layout.selectors[k:lower()]),'wrong Geo binding')
            end
        end
    end
    local count=0
    for p,digest in pairs(layout.links)do
        if p:match('%.srs$') then
            local tag=tag_for(p)
            local f=assert(refs[tag],'missing active SRS')
            assert(f.type=='local' and f.format=='binary' and f.path==cache..'/objects/'..digest,'wrong asset')
            count=count+1
        end
    end
    assert(count>=1100)
    local out=all(c.outbounds)
    assert(out.direct and out.direct.type=='direct' and not out.direct.detour,'invalid direct outbound')
    local function proxy(t)return t and out[t] and out[t].type~='direct' and out[t].type~='block' end
    assert(proxy(c.route.final) and c.route.default_domain_resolver.server=='remote')
    local program=object(cache..'/objects/'..assert(layout.links['policy.json'] or layout.links['v2/policy.json']))
    local foreign,local_dns,managed={},{},{}
    for _,item in ipairs(program.order) do
        managed[item.id]=true
        if item.part=='names' or item.part=='ranges' then
            local t=tag_for(item.file)
            if item.id=='dns-public-cn' or item.id=='dns-public-world' then
                local_dns[t]=item.id=='dns-public-cn' and cn_mode=='direct' and item.part=='names'
            else
                if item.outbound=='default' or item.outbound=='hy2' then foreign[t]=true end
                if item.dns=='adg' or policy.direct[item.id] then local_dns[t]=true end
            end
        end
    end
    for path in pairs(layout.links) do
        local id=path:match('^sing%-box/(Pf%w+)%.srs$') or path:match('split/(Pf%w+)%.%a+%.srs$')
        if id and not managed[id] and not policy.deny(id) then foreign[tag_for(path)]=true end
    end
    local direct_terms={domain={},domain_suffix={},domain_keyword={},domain_regex={},rule_set={}}
    local controls={action=true,outbound=true,network=true,port=true}
    local byTag,dnsTag,udp443,stun={}, {},0,0
    local allow,ads={},{}
    for _,p in ipairs(filters or {}) do
        if p.guard then allow[#allow+1]=p.tag end
        if p.guarded then ads[#ads+1]=p.tag end
    end
    local checked={}
    local function matches(rule,kind,layer)
        if rule.type~='logical' then
            for _,k in ipairs(rule.rule_set or {}) do
                for _,excluded in ipairs(allow) do assert(excluded~=k,'unconditional guard') end
                for _,blocked in ipairs(ads) do assert(blocked~=k,'unguarded advertising') end
            end
            return rule.rule_set or {}
        end
        assert(#allow>0 and #ads>0 and kind=='reject' and not checked[layer] and rule.mode=='and'
            and not rule.invert and not rule.rule_set and #rule.rules==2,'bad guard operator')
        local function same(a,b)
            assert(type(a)=='table' and #a==#b,'incomplete guard set')
            for i,k in ipairs(b) do assert(a[i]==k,'guard tags differ') end
        end
        local yes,no=rule.rules[1],rule.rules[2]
        assert(not yes.invert and no.invert==true and not yes.rules and not no.rules)
        same(yes.rule_set,ads);same(no.rule_set,allow)
        checked[layer]=true
        return yes.rule_set
    end
    local function collect(m,k,n,i)
        -- User-authored clauses may intentionally reuse a local Geo selector.
        -- First-match consistency is mandatory for the installed native groups.
        if not (k:match('^rr2%.') or k:match('^rrfilter%.')) then return end
        if m[k] then assert(m[k][1]==n,'inconsistent policy') else m[k]={n,i} end
    end
    for i,r in ipairs(c.route.rules)do
        if r.action=='route' or r.action=='reject' then
            local kind=r.action=='reject' and 'reject' or r.outbound=='direct' and 'direct' or proxy(r.outbound) and 'proxy'
            assert(kind)
            if r.protocol=='stun' then
                assert(stun==0 and kind==(opts.reject_foreign_stun and 'reject' or 'proxy'))
                stun=i
            end
            if r.port==443 and r.network=='udp' and r.action=='reject' then
                local next_rule=c.route.rules[i+1]
                assert(not r.outbound and next_rule.action=='route' and proxy(next_rule.outbound)
                    and not next_rule.network and not next_rule.port and not same(r,{},controls)
                    and same(r,next_rule,controls),'unscoped UDP 443 rejection')
                udp443=udp443+1
            else
                if kind=='direct' then
                    for field,terms in pairs(direct_terms) do
                        for _,v in ipairs(r[field] or {}) do terms[v]=true end
                    end
                end
                for _,k in ipairs(matches(r,kind,'route'))do
                    if k:match('^rr2%.') then
                        assert(same(r,{rule_set={k}},{action=true,outbound=true}),'native route scope changed')
                    end
                    if opts.block_foreign_quic and foreign[k] and kind=='proxy' then
                        local prev=c.route.rules[i-1]
                        assert(prev.action=='reject' and prev.port==443 and prev.network=='udp','missing UDP 443 guard')
                    end
                    collect(byTag,k,kind,i)
                end
            end
        end
    end
    assert(stun>0 and ((udp443>0)==opts.block_foreign_quic))
    local function route(k,n)
        local v=assert(byTag['rr2.'..k],k);assert(v[1]==n,k);return v[2]
    end
    local wx=route('split.PfWechat.names','direct')
    local wxip=route('split.PfWechat.ranges','direct')
    local rtc=route('group.rtc-cn','direct')
    local world=route('group.rtc-world',opts.reject_foreign_stun and 'reject' or 'proxy')
    local turn=route('network.stun-turn-ports',opts.reject_foreign_stun and 'reject' or 'proxy')
    assert(math.max(wx,wxip,rtc)<world and world<stun and stun<turn,'STUN priority changed')
    local function encrypted_route(key,expected)
        local pos=route(key,expected)
        if expected=='proxy' then assert(c.route.rules[pos].outbound==c.route.final,'wrong encrypted DNS exit') end
        return pos
    end
    local dot=encrypted_route('network.dot-doq',other)
    local function endpoint(region,expected)
        local positions={}
        for _,part in ipairs({'names','ranges'}) do
            local key='split.dns-public-'..region..'.'..part
            local pos=encrypted_route(key,expected)
            assert(pos<dot,'known encrypted DNS must precede port 853')
            positions[part]=pos
        end
        return positions
    end
    local public_world=endpoint('world',world_mode)
    local public_cn=endpoint('cn',cn_mode)
    assert(wx<public_world.names and math.max(public_world.names,public_world.ranges)<
        math.min(public_cn.names,public_cn.ranges) and dot<world,'encrypted DNS priority changed')
    local edu=route('split.education-direct.names','direct')
    local cn=route('split.cn-supplement.names','direct')
    local ip=route('group.cn-ip','direct')
    assert(wx<edu and edu<cn and cn<ip)
    local cur=require('uci').cursor()
    local cfg;cur:foreach('passwall2','global',function(s)cfg=cfg or s end)
    local shunt=assert(cfg.node)
    local choice=cur:get('passwall2',shunt,'PfAdsSafe')
    local ads=(choice and choice~='') or cur:get('passwall2','PfAdsSafe')~='shunt_rules'
    if ads then local a=route('group.PfAdsSafe','reject');assert(edu<a and a<cn) end
    local servers=all(c.dns.servers)
    assert(c.dns.final=='remote' and c.dns.reverse_mapping and servers.remote.detour==c.route.final)
    local resolvers={}
    for tag,d in pairs(servers)do
        if tag=='direct' then
            assert(d.type=='udp' and d.server=='127.0.0.1' and d.server_port==3053
                and (not d.detour or d.detour=='direct'),'invalid local DNS exit')
        else
            assert((d.type=='https' or d.type=='tls') and proxy(d.detour))
            assert(not d.tls or (d.tls.enabled~=false and not d.tls.insecure))
            resolvers[d.server]=true
        end
    end
    assert(resolvers['1.1.1.1'])
    assert((not not resolvers['8.8.8.8'])==triple and (not not resolvers['9.9.9.9'])==triple)
    for tag,d in pairs(servers) do
        if d.server=='1.1.1.1' and triple then
            assert(servers['mt3600be-google-'..tag].detour==d.detour)
            assert(servers['mt3600be-quad9-'..tag].detour==d.detour)
        end
    end
    local names,nodes=policy.nodes(cur)
    for _,o in pairs(out) do
        local host=policy.node_name(o.server)
        if host then
            assert(nodes[host] and same(o.domain_resolver,{server='direct'}),'node resolver changed')
        end
    end
    check_chain(c.dns.rules,servers,triple,cfg)
    local bootstrap=policy.family(cfg,'direct') and 2 or 1
    if #names>0 then
        assert(same(c.dns.rules[bootstrap],{action='route',server='direct',domain=names}),
            'missing or changed node bootstrap')
    end
    local dns_fields={rule_set=true,action=true,server=true,tag=true,timeout=true,rcode=true}
    for i,r in ipairs(c.dns.rules)do
        if r.server=='direct' then
            assert(r.action=='route' and not r.invert)
            local bounded=false
            for field,values in pairs(r) do
                if field~='action' and field~='server' then
                    local terms=direct_terms[field]
                    assert((terms or field=='rule_set') and type(values)=='table' and #values>0,'unbounded ADG rule')
                    for _,v in ipairs(values) do
                        assert(terms[v] or (i==bootstrap and field=='domain' and nodes[v]),'unconfirmed ADG name')
                        if field=='rule_set' and v:match('^rr2%.') then assert(local_dns[v],'unconfirmed ADG group') end
                    end
                    bounded=true
                end
            end
            assert(bounded,'unbounded ADG rule')
        elseif r.server then assert(servers[r.server]) end
        local kind=r.server=='direct' and 'direct' or r.server and 'remote' or r.rcode=='NXDOMAIN' and 'reject'
        if kind then
            local checked_scope=false
            for _,k in ipairs(matches(r,kind,'dns'))do
                assert(not k:match('%.ranges$'))
                if k:match('^rr2%.') then
                    if not checked_scope then
                        for field in pairs(r) do assert(dns_fields[field],'native DNS scope changed') end
                        checked_scope=true
                    end
                    local decision=assert(byTag[k],'DNS without native route')
                    if decision[1]=='reject' then
                        assert(kind=='reject','DNS not aligned with reject route')
                    elseif decision[1]=='direct' then
                        -- Selecting direct for a foreign service does not authorize ADG.
                        assert((local_dns[k] and kind=='direct') or
                            (not local_dns[k] and kind=='remote' and servers[r.server].detour==c.route.final),
                            'DNS not aligned with direct route')
                    else
                        local exit=c.route.rules[decision[2]].outbound
                        local detour=kind=='remote' and servers[r.server].detour
                        assert(detour and (detour==exit or policy.shared_bridge(out[exit],out[detour])),
                            'DNS not aligned with proxy route')
                    end
                end
                collect(dnsTag,k,kind,i)
            end
        end
    end
    for _,item in ipairs(program.order) do
        if item.part=='names' then
            local key=tag_for(item.file)
            assert(not byTag[key] or dnsTag[key],'missing native DNS decision')
        end
        if policy.direct[item.id] then
            local key=tag_for(item.file)
            assert(byTag[key] and byTag[key][1]=='direct','protected direct route changed')
            if item.part=='names' then
                assert(dnsTag[key] and dnsTag[key][1]=='direct','protected direct DNS changed')
            end
        end
    end
    for path in pairs(layout.links) do
        local id=path:match('^sing%-box/(Pf%w+)%.srs$')
        if id and policy.deny(id) then
            local key=tag_for(path)
            if byTag[key] or dnsTag[key] then
                assert(byTag[key] and byTag[key][1]=='reject' and dnsTag[key] and dnsTag[key][1]=='reject',
                    'deny-only selector changed')
            end
        end
    end
    local last=c.dns.rules[#c.dns.rules]
    assert(last.action=='route' and servers[last.server].server==(triple and '9.9.9.9' or '1.1.1.1') and not last.rule_set and not last.domain)
    assert(dnsTag['rr2.split.PfWechat.names'][1]=='direct')
    assert(dnsTag['rr2.group.rtc-world'][1]==(opts.reject_foreign_stun and 'reject' or 'remote'))
    assert(dnsTag['rr2.split.education-direct.names'][1]=='direct')
    local function check_endpoint_dns(region,expected)
        local d=assert(dnsTag['rr2.split.dns-public-'..region..'.names'])
        assert(d[1]==(expected=='proxy' and 'remote' or expected),'encrypted DNS resolution mismatch')
        return d[2]
    end
    local wd=check_endpoint_dns('world',world_mode)
    local cd=check_endpoint_dns('cn',cn_mode)
    -- The DNS optimizer merges adjacent selectors with identical actions.
    -- A shared row is safe because each tag's expected action was checked above.
    assert(dnsTag['rr2.split.PfWechat.names'][2]<wd and wd<=cd and cd<=dnsTag['rr2.group.rtc-world'][2],
        'encrypted DNS resolution priority changed')
    local function optional_reject(tag,active)
        if active then
            assert(byTag[tag] and byTag[tag][1]=='reject' and dnsTag[tag] and dnsTag[tag][1]=='reject',tag)
        else assert(not byTag[tag] and not dnsTag[tag],tag) end
    end
    optional_reject('rr2.group.firefox-canary',opts.firefox_canary)
    optional_reject('rr2.group.ads-cn-extra',opts.extra_ads)
    local expected={}
    if options and (options.balanced_filter or options.phishing_active) then
        for _,part in ipairs(assert(filters)) do
            if part.tag:match('^rrfilter%.phishing%-active%-%d%d%d$') then
                assert(options.phishing_active,'unexpected phishing pack')
            else
                assert(options.balanced_filter,'unexpected balanced pack')
            end
            local v=assert(refs[part.tag])
            assert(v.type=='local' and v.format=='binary' and v.path==part.path)
            assert(not expected[part.tag]);expected[part.tag]=true
            if part.guard then
                assert(checked.dns and checked.route)
                optional_reject(part.tag,false)
            else
                optional_reject(part.tag,true)
                assert(byTag[part.tag][2]>wx and dnsTag[part.tag][2]>dnsTag['rr2.split.PfWechat.names'][2])
            end
        end
    end
    for k in pairs(refs) do
        if k:match('^rrfilter%.') then assert(expected[k],'unexpected filter shard') end
    end
    optional_reject('rr2.group.PfAdsSafe',ads)
    -- Check first decisions in the published order. Only an authenticated
    -- deny-only slot may precede the filters, after all protected predicates.
    local software={}
    for _,s in ipairs(program.optional_slots or {}) do
        if s.part=='names' and s.before=='PfAdsSafe' and s.id:match('^PfOpt%w+$')
            and #s.choices==1 and s.choices[1]=='reject' and s.file=='sing-box/'..s.id..'.srs' then
            software[tag_for(s.file)]=true
        end
    end
    for _,map in ipairs({byTag,dnsTag}) do
        local dns=map==dnsTag
        local wxpos=dns and map['rr2.split.PfWechat.names'][2] or math.max(wx,wxip)
        local protected,before,previous,barrier={},true,0,0
        for _,item in ipairs(program.order) do
            if item.id=='PfAdsSafe' then before=false end
            local key=item.file and tag_for(item.file)
            if key and map[key] then
                local pos=map[key][2]
                assert(previous<pos or (dns and previous==pos),'native priority changed')
                previous=pos
                if before then protected[key]=true;barrier=pos end
                if item.id=='PfEducationBistu' or item.id=='PfEducationChaoxing' or item.id=='education-direct' then
                    assert(wxpos<pos,'WeChat must precede campus')
                end
            end
        end
        -- Local additions belong after protection. Exact node bootstrap names
        -- and the fallback/family actions were independently checked above.
        local rules=dns and c.dns.rules or c.route.rules
        for i=1,barrier do
            local r=rules[i]
            if dns then
                assert((r.rule_set and protected[r.rule_set[1]]) or r.action=='respond' or
                    (r.action=='predefined' and r.rcode=='NOERROR') or
                    (#names>0 and i==bootstrap),'unexpected early DNS decision')
            else
                assert((r.rule_set and protected[r.rule_set[1]]) or i==stun or
                    r.action=='hijack-dns' or r.action=='sniff','unexpected early route decision')
            end
        end
        local last,first={},{}
        local function stage(i,tag)
            local pos=assert(map[tag],tag)[2]
            first[i]=math.min(first[i] or pos,pos)
            last[i]=math.max(last[i] or pos,pos)
        end
        for _,p in ipairs(filters or {}) do
            if not p.guard then stage(p.guarded and 2 or 1,p.tag) end
        end
        if opts.extra_ads then stage(3,'rr2.group.ads-cn-extra') end
        if ads then stage(4,'rr2.group.PfAdsSafe') end
        for tag in pairs(map) do
            if software[tag] then stage(0,tag)
            elseif tag:match('^rr2%.') and not protected[tag] and tag~='rr2.group.ads-cn-extra'
                and tag~='rr2.group.PfAdsSafe' then stage(5,tag) end
        end
        for i=0,5 do
            if first[i] then
                -- With no intervening filter an adjacent service can share
                -- the last compacted direct DNS rule.
                assert(barrier<first[i] or (dns and i==5 and barrier==first[i]),
                    'security and advertising priority mismatch')
                barrier=last[i]
            end
        end
    end
    check_local(c,local_rules)
    return count
end
return check
