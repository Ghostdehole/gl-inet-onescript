-- Helpers for a release transaction. All paths are supplied by the local script.
local json = require('luci.jsonc')
local function read(path)
    local f = assert(io.open(path, 'rb'))
    local data = f:read('*a')
    f:close()
    return data
end
local command = arg[1]
local names={'geosite.dat','geoip.dat','cn-supplement.srs','education-direct.srs','catalog.json','policy.json'}
local function catalogue(dir)
    local entries, indexed = {}, {}
    for _,name in ipairs({'policy.json','catalog.json'}) do
        local list = assert(json.parse(read(dir..'/'..name)))
        assert(type(list)=='table' and #list >= (name=='catalog.json' and 700 or 40) and #list <= 10000)
        for _,o in ipairs(list) do
            assert(type(o.id)=='string' and o.id:match('^Pf[%w_]+$') and not indexed[o.id])
            assert(type(o.label)=='string' and #o.label>0 and not o.label:find('%c') and type(o.rank)=='number')
            assert(({before_world=1,before_directfront=1,before_proxyfront=1,before_cn=1})[o.position])
            assert(type(o.domains)=='table' and type(o.ips)=='table' and #o.domains+#o.ips>0)
            for _,value in ipairs(o.domains) do
                local ads=o.id=='PfAdsSafe' and value=='rule-set:local:/usr/share/routing-rules/current/ads.srs'
                assert(type(value)=='string' and not value:find('%c') and (ads or ({geosite=1,domain=1,full=1,regexp=1,keyword=1})[value:match('^([a-z]+):')]))
            end
            for _,value in ipairs(o.ips) do assert(type(value)=='string' and (value:match('^geoip:[%w_.!@-]+$') or value:match('^[%x.:/]+$'))) end
            indexed[o.id]=o
            if not o.locked and not o.private then entries[#entries+1]=o end
        end
    end
    return entries,indexed
end
if command == 'manifest' then
    local j = assert(json.parse(read(arg[2])))
    assert(j.draft == false and j.prerelease == false)
    local tag = assert(j.tag_name)
    assert(tag:match('^[%w][%w_%.%-]*$') and #tag <= 100)
    local base = 'https://github.com/Ghostdehole/routing-rules/releases/download/' .. tag .. '/'
    local assets, wanted = {}, {}
    for _,n in ipairs(names) do wanted[n]=true end
    wanted['ads.srs']=true
    for _, x in ipairs(j.assets or {}) do
        if wanted[x.name] then
            assert(not assets[x.name] and x.state == 'uploaded' and x.browser_download_url == base .. x.name)
            local sha = (type(x.digest) == 'string' and x.digest:match('^sha256:([0-9a-f]+)$'))
            assert(sha and #sha == 64 and x.size >= 5 and x.size < 100000000)
            assets[x.name] = string.format('%s %d %s', sha, x.size, x.name)
        end
    end
    print(tag)
    for _, name in ipairs(names) do print((assert(assets[name], name))) end
    if assets['ads.srs'] then print(assets['ads.srs']) end
elseif command == 'catalog' then
    local entries=catalogue(arg[2])
    print('Validated '..#entries..' searchable platform definitions')
elseif command == 'sync' then
    -- Only replace previously published values that the user kept intact.
    -- Existing user choices live on the shunt node and are deliberately separate.
    local cur=require('uci').cursor(arg[2],arg[3])
    local old
    if arg[6]=='ui' then
        old={}
        for _,item in ipairs(assert(json.parse(read(arg[4])))) do old[item.id]=item end
    else
        local entries
        entries,old=catalogue(arg[4])
    end
    local _,new=catalogue(arg[5])
    local changes=0
    for id,old_entry in pairs(old) do
        local entry=new[id]
        if entry and cur:get('passwall2',id)=='shunt_rules' and cur:get('passwall2',id,'group')=='CN' then
            for _,key in ipairs({'domains','ips'}) do
                local option=key=='ips' and 'ip_list' or 'domain_list'
                local a,b=table.concat(old_entry[key],'\n'),table.concat(entry[key],'\n')
                if a~=b and a==(cur:get('passwall2',id,option) or '') then
                    if b=='' then cur:delete('passwall2',id,option) else cur:set('passwall2',id,option,b) end
                    changes=changes+1
                end
            end
            if old_entry.label~=entry.label and cur:get('passwall2',id,'remarks')==old_entry.label then
                cur:set('passwall2',id,'remarks',entry.label)
                changes=changes+1
            end
        end
    end
    if changes>0 then assert(cur:commit('passwall2')) end
    print('Existing managed rule fields refreshed: '..changes)
elseif command == 'swap' then
    assert(os.rename(arg[2],arg[3]))
elseif command == 'selections' then
    local uci=require('uci')
    local old,current=uci.cursor(arg[2],arg[4]),uci.cursor(arg[3],arg[4])
    local options={'default_node','main_node','preproxy_enabled'}
    old:foreach('passwall2','shunt_rules',function(r) options[#options+1]=r['.name'] end)
    local keys, assigned, shunts=0,0,0
    old:foreach('passwall2','nodes',function(s)
        if s.protocol~='_shunt' then return end
        shunts=shunts+1
        local id=s['.name']
        assert(current:get('passwall2',id,'protocol')=='_shunt','an existing shunt node disappeared')
        for _,k in ipairs(options) do
            assert(s[k]==current:get('passwall2',id,k),'an existing egress selection changed')
            keys=keys+1
            if s[k] then assigned=assigned+1 end
        end
    end)
    assert(shunts>0)
    print(string.format('All %d original egress fields equal (%d configured, %d shunts)',keys,assigned,shunts))
elseif command=='references' then
    local cur=require('uci').cursor(arg[2],arg[3])
    local set={}
    cur:foreach('passwall2','shunt_rules',function(r)
        for _,key in ipairs({'domain_list','ip_list'}) do
            for text in (r[key] or ''):gmatch('[^\n\r]+') do
                local kind,tag=text:match('^(geo%w+):([%w_!@.-]+)$')
                if kind=='geoip' or kind=='geosite' then set[kind..'-'..tag:lower()]=true end
            end
        end
    end)
    for k in pairs(set) do print(k) end
elseif command=='ads' then
    local cur=require('uci').cursor(arg[2],arg[3])
    local cfg,id='passwall2','PfAdsSafe'
    local link='rule-set:local:/usr/share/routing-rules/current/ads.srs'
    local inert='full:routing-ad-filter-disabled.invalid'
    local status=arg[4]
    assert(status=='present' or status=='absent')
    local target=status=='present' and link or inert
    if cur:get(cfg,id) then
        local old=cur:get(cfg,id,'domain_list')
        assert(cur:get(cfg,id)=='shunt_rules' and cur:get(cfg,id,'group')=='CN' and (old==link or old==inert),'advertising section conflicts with custom configuration')
        if target~=old then cur:set(cfg,id,'domain_list',target);assert(cur:commit(cfg)) end
    elseif status=='present' then
        local edu,i=nil,0
        cur:foreach(cfg,nil,function(s) if s['.name']=='PfEduDirect' then edu=i end;i=i+1 end)
        assert(edu,'missing education first-priority group')
        local shunt;cur:foreach(cfg,'global',function(s) shunt=s.node end)
        assert(shunt and cur:get(cfg,shunt,'protocol')=='_shunt')
        cur:set(cfg,id,'shunt_rules')
        cur:set(cfg,id,'group','CN')
        local _,byid=catalogue(arg[5])
        cur:set(cfg,id,'remarks',assert(byid[id],'missing published ad policy').label)
        cur:set(cfg,id,'domain_list',link)
        cur:set(cfg,shunt,id,'_blackhole')
        assert(cur:reorder(cfg,id,edu+1))
        assert(cur:commit(cfg))
    end
elseif command == 'semantic' then
    -- Return the ordered runtime identity without mutable service bookkeeping.
    local cur = require('uci').cursor(arg[2], arg[3])
    local function kv(s)
        local keys = {}
        for k in pairs(s) do
            if k:sub(1,1) ~= '.' and k ~= 'flush_set' and k ~= 'dnsmasq_dns_redirect' then keys[#keys+1] = k end
        end
        table.sort(keys)
        for _,k in ipairs(keys) do
            local v = s[k]
            print(json.stringify({k,v}))
        end
    end
    cur:foreach('passwall2', nil, function(s)
        print(s['.type'], s['.anonymous'] and '' or s['.name'])
        kv(s)
    end)
elseif command == 'config' then
    local cfg = 'passwall2'
    local cur = require('uci').cursor(arg[2],arg[3])
    local rule, shunt, anchor, broad, personal
    cur:foreach(cfg,'global_rules',function(s) assert(not rule);rule=s['.name'] end)
    cur:foreach(cfg,'global',function(s) assert(not shunt);shunt=s.node end)
    assert(rule and shunt and cur:get(cfg,shunt,'protocol') == '_shunt' and cur:get(cfg,shunt,'shunt_group') == 'CN')
    if not cur:get(cfg, 'PfLocalDirect') then
        -- The clean path only touches the transaction's private config copy.
        -- A partly configured adapter needs the operator's review.
        local entries = assert(json.parse(read(arg[4]..'/policy.json')))
        for _,e in ipairs(entries) do
            assert(not cur:get(cfg,e.id) and not cur:get(cfg,shunt,e.id),'existing platform rule: '..e.id)
        end
        local node=cur:get(cfg,shunt,'default_node')
        assert(node and cur:get(cfg,node)=='nodes', 'select an existing default proxy on the CN shunt')
        local anchors={before_world='WorldFirst',before_directfront='DirectFront',before_proxyfront='ProxyFront',before_cn='CN'}
        local function index_of(id)
            local n=0
            cur:foreach(cfg,nil,function(s) if s['.name']==id then return false end;n=n+1 end)
            return n
        end
        if not cur:get(cfg,'CN') then
            cur:set(cfg,'CN','shunt_rules')
            for k,v in pairs({remarks='中国大陆 IP',group='CN',ip_list='geoip:cn'}) do cur:set(cfg,'CN',k,v) end
            cur:set(cfg,shunt,'CN','_direct')
        end
        local ordered={'WorldFirst','DirectFront','ProxyFront','CN'}
        for i,id in ipairs(ordered) do
            if not cur:get(cfg,id) then
                cur:set(cfg,id,'shunt_rules')
                cur:set(cfg,id,'remarks',id)
                cur:set(cfg,id,'group','CN')
                -- Empty anchor rows have no assigned outbound or match expressions.
                for j=i+1,#ordered do
                    if cur:get(cfg,ordered[j]) then
                        assert(cur:reorder(cfg,id,index_of(ordered[j])));break
                    end
                end
            end
            assert(cur:get(cfg,id)=='shunt_rules' and cur:get(cfg,id,'group')=='CN','foreign anchor: '..id)
        end
        local last=-1
        for _,id in ipairs(ordered) do
            local n=index_of(id);assert(n>last,'custom anchor order');last=n
        end
        table.sort(entries,function(a,b) return a.rank<b.rank or (a.rank==b.rank and a.id<b.id) end)
        for _,e in ipairs(entries) do
            if e.id~='PfAdsSafe' then
                local dest=assert(({direct='_direct',hy2='_default',default='_default'})[e.outbound],'unknown outbound')
                cur:set(cfg,e.id,'shunt_rules')
                cur:set(cfg,e.id,'remarks',e.label);cur:set(cfg,e.id,'group','CN')
                if #e.domains>0 then cur:set(cfg,e.id,'domain_list',table.concat(e.domains,'\n')) end
                if #e.ips>0 then cur:set(cfg,e.id,'ip_list',table.concat(e.ips,'\n')) end
                cur:set(cfg,shunt,e.id,dest)
                assert(cur:reorder(cfg,e.id,index_of(assert(anchors[e.position]))))
            end
        end
    end
    local index = 0
    cur:foreach(cfg,nil,function(s)
        if s['.name'] == 'CN' then anchor=index end
        if s['.name'] == 'PfDomainsWorld' then broad=index end
        if s['.name'] == 'PfLocalDirect' then personal=index end
        index=index+1
    end)
    assert(anchor and broad and personal and personal < broad and broad < anchor and not cur:get(cfg,'PfCnSupplement') and not cur:get(cfg,'PfEduDirect'))
    cur:set(cfg, 'PfCnSupplement', 'shunt_rules')
    cur:set(cfg, 'PfCnSupplement','remarks','中国大陆补充域名与地址')
    cur:set(cfg, 'PfCnSupplement','group','CN')
    cur:set(cfg, 'PfCnSupplement','domain_list','rule-set:local:/usr/share/routing-rules/current/cn-supplement.srs')
    cur:set(cfg, shunt, 'PfCnSupplement','_direct')
    assert(cur:reorder(cfg,'PfCnSupplement',anchor))
    cur:set(cfg,'PfEduDirect','shunt_rules')
    cur:set(cfg,'PfEduDirect','remarks','北信科与超星学习通')
    cur:set(cfg,'PfEduDirect','group','CN')
    cur:set(cfg,'PfEduDirect','domain_list','rule-set:local:/usr/share/routing-rules/current/education-direct.srs')
    cur:set(cfg,shunt,'PfEduDirect','_direct')
    assert(cur:reorder(cfg,'PfEduDirect',personal+1))
    local base='https://github.com/Ghostdehole/routing-rules/releases/latest/download/'
    cur:set(cfg,rule,'v2ray_location_asset','/usr/share/routing-rules/current/')
    cur:set(cfg,rule,'geosite_url',base .. 'geosite.dat')
    cur:set(cfg,rule,'geoip_url',base .. 'geoip.dat')
    -- Keep all unrelated settings and schedules. Native Geo updates cannot
    -- replace a single file in a release managed as one immutable dataset.
    cur:set(cfg,rule,'geoip_update','0')
    cur:set(cfg,rule,'geosite_update','0')
    assert(cur:commit(cfg))
elseif command == 'test' then
    local j=assert(json.parse(read(arg[2])))
    local function source_route(name)
        local path='/usr/share/routing-rules/current/'..name..'.srs'
        local t='rs_'..name
        local ref, route=false,false
        for _,r in ipairs(j.route.rule_set or {}) do if r.tag == t and r.path == path and r.format == 'binary' then ref=true end end
        for i,r in ipairs(j.route.rules or {}) do
            if r.outbound=='direct' then
                for _,v in ipairs(r.rule_set or {}) do if v==t then route=i end end
            end
        end
        assert(ref and route, 'running core lacks a direct rule for '..name)
        return route
    end
    local education,cn=source_route('education-direct'),source_route('cn-supplement')
    assert(education<cn)
    local cur=require('uci').cursor()
    local shunt;cur:foreach('passwall2','global',function(s) shunt=s.node end)
    if cur:get('passwall2',shunt,'PfAdsSafe')=='_blackhole' and cur:get('passwall2','PfAdsSafe','domain_list')=='rule-set:local:/usr/share/routing-rules/current/ads.srs' then
        local path,dns,route=false,false,false
        for _,s in ipairs(j.route.rule_set) do if s.tag=='rs_ads' and s.path=='/usr/share/routing-rules/current/ads.srs' and s.format=='binary' then path=true end end
        for i,r in ipairs(j.route.rules) do for _,a in ipairs(r.rule_set or {}) do if a=='rs_ads' and r.action=='reject' then route=i end end end
        for _,r in ipairs(j.dns.rules) do for _,a in ipairs(r.rule_set or {}) do if a=='rs_ads' and r.action=='predefined' and r.rcode=='NOERROR' and not r.answer then dns=true end end end
        assert(path and dns and route and education<route and route<cn,'ad route or DNS rejection order is invalid')
    end
else
    error('Unexpected operation')
end
