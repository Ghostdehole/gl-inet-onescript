-- Run the real shunt renderer, DNS compactor and activation verifier. All
-- policy objects, UCI data and upstream-generated route rows stay in memory.
local personal=assert(arg[1],'expected path to personal/')
local engine=personal..'/rules/engine/'
local cache='/fixture'
local files={}
package.loaded['luci.jsonc']={parse=function(key) return assert(files[key],key) end}
local render=dofile(engine..'render.lua')
local verify=dofile(engine..'verify.lua')
io.open=function(path,mode)
    assert(mode=='rb' and files[path],path)
    return {read=function() return path end,close=function() end}
end

local function trial(legacy,reviewed,choice,replace,triple)
    local prefix=legacy and 'v2/' or ''
    local links,order={},{}
    local program={schema=2,scope='forwarded-clients',dns_final='remote',final='default',order=order}
    -- A published order takes precedence over the old built-in list.
    if not legacy then program.router={late_services={'PfSony','PfNvidia'}} end
    links[prefix..'policy.json']='policy'
    files[cache..'/layout.json']={links=links}
    files[cache..'/objects/policy']=program
    local function asset(path) links[path]=path;return path end
    -- Preserve the minimum package size check without needing a release download.
    for i=1,1100 do asset('sing-box/unused'..i..'.srs') end
    local function add(id,out,part,split)
        part=part or 'names'
        local row={id=id,part=part,outbound=out,priority=#order+1}
        if part=='protocol' then row.protocol='stun'
        elseif part=='transport' then row.file=asset(prefix..'network/'..id..'.srs')
        elseif split then row.file=asset(prefix..'split/'..id..'.'..part..'.srs')
        else row.file=asset('sing-box/'..id..'.srs') end
        if part=='names' then row.dns=({direct='adg',reject='reject',default='remote'})[out] end
        order[#order+1]=row
    end
    add('PfWechat','direct','ranges',true)
    add('PfWechat','direct','names',true)
    add('rtc-cn','direct')
    for _,id in ipairs({'dns-public-world','dns-public-cn'}) do
        add(id,'default','names',true)
        add(id,'default','ranges',true)
    end
    add('dot-doq','default','transport')
    add('rtc-world','default')
    add('stun-protocol','default','protocol')
    add('stun-turn-ports','default','transport')
    add('education-direct','direct','names',true)
    add('PfAdsSafe','reject')
    add('PfOverseasRegion','default')
    add('hong-kong','default','names',true)
    if reviewed then
        -- Desktop-only reviewed-cn may be installed but has no router row.
        asset('sing-box/reviewed-cn.srs')
        add('reviewed-world-specific','default')
        add('reviewed-cn-specific','direct')
        add('reviewed-world','default')
    end
    add('shopping-cn','direct')
    add('PfDomesticRegion','direct','names',true)
    if reviewed then add('reviewed-world-late','default')
    elseif not legacy then asset('sing-box/reviewed-world-late.srs') end
    add('PfDomainsCn','direct')
    add('PfDomainsWorld','default')
    add('cn-supplement','direct','names',true)
    add('PfDomesticRegion','direct','ranges',true)
    add('PfRangeOnly','default','ranges')
    add('cn-ip','direct','ranges')
    asset('sing-box/PfAcer.srs')
    asset('sing-box/PfSony.srs')
    asset(legacy and 'v2/split/PfNvidia.names.srs' or 'sing-box/PfNvidia.srs')

    local global={node='test',localhost_proxy='0',remote_dns_detour='remote',remote_dns_query_strategy='UseIPv4'}
    local node={protocol='_shunt',type='sing-box',shunt_group='CN'}
    local sections,by_id,recorded,published={},{},{},{}
    local rules={{action='hijack-dns'},{action='sniff'}}
    local function select_row(id,action,stock,custom)
        local section={['.name']=id,remarks=id,group='CN'}
        sections[#sections+1]=section;by_id[id]=section
        node[id]=action
        if not action or action=='' then return end
        local output=({_direct='direct',_default='proxy'})[action] or action
        local rule=action=='_blackhole' and {action='reject'} or {action='route',outbound=output}
        if stock then
            published[id]={domains={stock},ips={}}
            if not (id=='PfNvidia' and replace) then
                section.domain_list=stock
                local site=stock:match('^geosite:(.+)$')
                rule.rule_set={site and 'geosite-'..site or 'rs_ads'}
            end
        end
        if custom then
            section.domain_list=(section.domain_list or '')..'\nfull:'..custom
            rule.domain={custom}
        end
        rules[#rules+1]=rule;recorded[id]=rule
    end
    select_row('PfAdsSafe','_blackhole','rule-set:local:/usr/share/routing-rules/current/ads.srs')
    select_row('PfAcer','video','geosite:acer')
    select_row('PfSony','_blackhole','geosite:sony')
    select_row('PfNvidia',choice,'geosite:nvidia','edited.invalid')
    select_row('ProxyFront','video',nil,'proxy-front.invalid')
    select_row('ProviderIP','video',nil,'provider.invalid')
    select_row('PfRangeOnly','video',nil,'range-only.invalid')
    select_row('CN','_direct')
    package.loaded.uci={cursor=function() return {
        get_all=function(_,_,id) assert(id=='test');return node end,
        get=function(_,_,id,key)
            if id=='test' then return node[key] end
            if by_id[id] then return 'shunt_rules' end
        end,
        foreach=function(_,_,kind,visit)
            if kind=='global' then visit(global)
            elseif kind=='shunt_rules' then for _,r in ipairs(sections) do visit(r) end
            else assert(kind=='nodes');visit(node) end
        end
    } end}
    local config={route={final='proxy',rules=rules},outbounds={
        {type='direct',tag='direct'},
        {type='socks',tag='proxy',server='127.0.0.1',server_port=22400},
        {type='socks',tag='video',server='127.0.0.1',server_port=22401}},
        dns={servers={
            {type='udp',tag='direct',server='127.0.0.1',server_port=3053},
            {type='https',tag='remote',server='1.1.1.1',path='/dns-query',detour='proxy'}}}}
    local opts={encrypted_dns_cn='direct',encrypted_dns_world='proxy',encrypted_dns_853='reject',
        triple_dns=triple,block_foreign_quic=triple,extra_ads=false,firefox_canary=false}
    local result,stats=render(config,cache,opts,recorded,personal..'/dns/mt3600be_dns.lua',{},published)
    assert(verify(result,cache,opts,{},stats.local_rules)==stats.assets)

    local detour={direct='direct'}
    for _,s in ipairs(result.dns.servers) do detour[s.tag]=s.detour or s.tag end
    local function first(rows,matches)
        for i,row in ipairs(rows) do
            -- TCP and DNS A decisions. The verifier checks UDP guards and
            -- AAAA policy, including the compacted resolver fallback rows.
            if not row.network and not row.query_type then
                for _,values in ipairs({row.rule_set or {},row.domain or {}}) do
                    for _,key in ipairs(values) do
                        if matches[key] then return i,row,key end
                    end
                end
            end
        end
    end
    local function group(id) return 'rr2.group.'..id end
    local late=group(reviewed and 'reviewed-world-late' or 'PfDomainsCn')
    local local_tag='rr2.split.PfDomesticRegion.names'
    local platform=legacy and 'rr2.split.PfNvidia.names' or group('PfNvidia')
    local function check(keys,winner,out,dns)
        local labels={}
        for _,key in ipairs(keys) do labels[key]=true end
        local _,r,key=first(result.route.rules,labels)
        assert(key==winner and (r.outbound or r.action)==out,'route: '..winner)
        local _,d,dkey=first(result.dns.rules,labels)
        assert(dkey==winner and (detour[d.server] or d.rcode)==dns,'DNS: '..winner)
    end
    local function absent(key)
        assert(not first(result.route.rules,{[key]=true}) and not first(result.dns.rules,{[key]=true}),key)
    end
    absent(group('reviewed-cn'))
    local early=group(reviewed and 'reviewed-world' or 'shopping-cn')
    check({group('PfAdsSafe'),group('PfAcer'),early},group('PfAdsSafe'),'reject','NXDOMAIN')
    check({group('PfAcer'),early},group('PfAcer'),'video','video')
    check({local_tag,group('PfSony'),late},local_tag,'direct','direct')
    check({group('PfSony'),late},group('PfSony'),'reject','NXDOMAIN')
    for _,name in ipairs({'proxy-front.invalid','provider.invalid','range-only.invalid'}) do
        check({name,late},name,'video','video')
    end
    if reviewed then
        local narrow=group('reviewed-world-specific')
        local specific=group('reviewed-cn-specific')
        check({group('PfAcer'),narrow},group('PfAcer'),'video','video')
        check({narrow,specific,early},narrow,'proxy','proxy')
        check({specific,early,group('shopping-cn')},specific,'direct','direct')
        check({early,group('shopping-cn')},early,'proxy','proxy')
        check({late,group('PfDomainsCn')},late,'proxy','proxy')
    end
    if choice~='' then
        local out=({_blackhole='reject',_default='proxy',_direct='direct'})[choice] or choice
        -- Manually selecting a foreign service as direct does not authorize ADG.
        local dns=out=='reject' and 'NXDOMAIN' or out=='video' and 'video' or 'proxy'
        check({'edited.invalid',late},'edited.invalid',out,dns)
        if not replace then
            check({platform,late},platform,out,dns)
            if legacy then check({platform,group('PfSony'),late},platform,out,dns)
            else check({platform,group('PfSony'),late},group('PfSony'),'reject','NXDOMAIN') end
            check({local_tag,platform},local_tag,'direct','direct')
        end
    else absent('edited.invalid') end
    if replace or choice=='' then
        absent(platform)
        local fallback=reviewed and 'proxy' or 'direct'
        check({platform,late},late,fallback,fallback)
    end
end

for _,legacy in ipairs({false,true}) do
    for _,reviewed in ipairs({false,true}) do
        for _,triple in ipairs({false,true}) do
            for _,choice in ipairs({'','video','_default','_direct','_blackhole'}) do
                trial(legacy,reviewed,choice,false,triple)
            end
            trial(legacy,reviewed,'video',true,triple)
        end
    end
end
print('PASS reviewed routing: 48 shunt, DNS, edit and recovery cases')
