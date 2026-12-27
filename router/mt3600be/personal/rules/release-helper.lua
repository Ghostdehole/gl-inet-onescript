-- Helpers for a release transaction. All paths are supplied by the local script.
local json = require('luci.jsonc')
local function read(path)
    local f = assert(io.open(path, 'rb'))
    local data = f:read('*a')
    f:close()
    return data
end
local command = arg[1]
local names={'geosite.dat','geoip.dat','cn-supplement.srs','education-direct.srs','catalog.json','policy.json','ads.srs'}
local anchors={before_world='WorldFirst',before_directfront='DirectFront',before_proxyfront='ProxyFront',before_cn='CN'}
local positions={'before_world','before_directfront','before_proxyfront','before_cn'}
local destinations={direct='_direct',default='_default',hy2='_default',reject='_blackhole'}
local function by_rank(a,b) return a.rank<b.rank or (a.rank==b.rank and a.id<b.id) end
local function defaults(row)
    return {remarks=row.label,group='CN',domain_list=table.concat(row.domains,'\n'),ip_list=table.concat(row.ips,'\n')}
end
local function add_rule(cur,row,shunt)
    local cfg='passwall2'
    local destination=assert(destinations[row.outbound],'unknown published default: '..row.id)
    assert(cur:set(cfg,row.id,'shunt_rules'))
    for key,value in pairs(defaults(row)) do if value~='' then assert(cur:set(cfg,row.id,key,value)) end end
    assert(cur:set(cfg,shunt,row.id,destination))
end
local function policy(dir)
    local rows=assert(json.parse(read(dir..'/policy.json')))
    local index,ordered={},{}
    for _,r in ipairs(rows) do
        -- The ad database can be optional when rolling back to older releases.
        if r.id~='PfAdsSafe' then index[r.id]=r; ordered[#ordered+1]=r end
    end
    table.sort(ordered,by_rank)
    return index,ordered
end
local function managed_sequence(ordered,include)
    local result={}
    for _,pos in ipairs(positions) do
        for _,r in ipairs(ordered) do if r.position==pos and include(r.id) then result[#result+1]=r.id end end
        result[#result+1]=anchors[pos]
    end
    return result
end
local function section_indices(cur)
    local positions,n={},0
    cur:foreach('passwall2',nil,function(s) positions[s['.name']]=n; n=n+1 end)
    return positions
end
-- The aggregate campus selector is local to this adapter. In the published
-- order the first two CN rules are the owner's direct list and WeChat.
local function campus_anchor(indices)
    local first=indices.PfLocalDirect
    if first and indices.PfWechat==first+1 then return 'PfWechat' end
    return 'PfLocalDirect'
end

-- Repair only the legacy installer layout in a staged config. Stop at any
-- unknown section. Never move a user's service, set an outbound or add a row.
local function priority_front(cur,byid)
    local cfg='passwall2'
    local n=section_indices(cur)
    local first=n.PfLocalDirect
    if not first or not n.PfEduDirect or not n.PfWechat then return false end
    local ids={}
    for id,i in pairs(n) do ids[i]=id end
    local function managed(id)
        return id and cur:get(cfg,id)=='shunt_rules' and cur:get(cfg,id,'group')=='CN'
    end
    for _,id in ipairs({'PfLocalDirect','PfWechat','PfEduDirect'}) do
        if not managed(id) then return false end
    end
    local function control(id)
        return id and byid[id] and id:match('^PfOpt%w+$') and managed(id)
    end
    local changed=false
    if n.PfEduDirect==first+1 then
        local i=first+2
        while control(ids[i]) do i=i+1 end
        if ids[i]=='PfAdsSafe' and managed(ids[i]) then i=i+1 end
        if ids[i]~='PfWechat' then return false end
        assert(cur:reorder(cfg,'PfWechat',first+1))
        changed=true
        n=section_indices(cur)
        for id,j in pairs(n) do ids[j]=id end
    end
    if n.PfWechat~=first+1 or n.PfEduDirect~=first+2 or not managed('PfAdsSafe') then return changed end
    -- Fresh installs can also have the two locked education rows. Preserve
    -- their relative order and all existing opt-in control choices.
    local i=first+3
    while control(ids[i]) do i=i+1 end
    if ids[i]=='PfAdsSafe' then
        local last=i
        while true do
            local id=ids[last+1]
            if not (control(id) or ((id=='PfEducationBistu' or id=='PfEducationChaoxing') and managed(id))) then break end
            last=last+1
        end
        if last>i then assert(cur:reorder(cfg,'PfAdsSafe',last));changed=true end
    end
    return changed
end
local function update_policy(cur,old_dir,new_dir,old_catalog,ledger)
    local cfg='passwall2'
    local prior,prior_order=policy(old_dir)
    local next_rules,next_order=policy(new_dir)
    local shunt
    cur:foreach(cfg,'global',function(s) assert(not shunt);shunt=s.node end)
    assert(shunt and cur:get(cfg,shunt,'protocol')=='_shunt' and cur:get(cfg,shunt,'shunt_group')=='CN','Select a CN shunt for policy synchronization')
    local shunts={}
    cur:foreach(cfg,'nodes',function(s) if s.protocol=='_shunt' then shunts[#shunts+1]=s end end)
    local edited,inserted,retired=0,{},{}
    local start=section_indices(cur)
    local preserve_position={}
    local old_ids=managed_sequence(prior_order,function(id) return start[id]~=nil end)
    for i,id in ipairs(old_ids) do
        if prior[id] and ((i>1 and start[old_ids[i-1]] and start[id]<start[old_ids[i-1]]) or
                (old_ids[i+1] and start[old_ids[i+1]] and start[id]>start[old_ids[i+1]])) then preserve_position[id]=true end
    end
    local stock_position={}
    for _,pair in ipairs({{'PfEduDirect',campus_anchor(start),1},{'PfAdsSafe','PfEduDirect',1},{'PfCnSupplement','CN',-1}}) do
        stock_position[pair[1]]=start[pair[1]] and start[pair[2]] and start[pair[1]]==start[pair[2]]+pair[3]
    end
    local function references(row,outbound)
        for _,s in ipairs(shunts) do
            for k,v in pairs(s) do
                if k==row.id and not (s['.name']==shunt and v==outbound) then return true end
                if k:sub(1,#row.id+1)==row.id..'_' then return true end
            end
        end
        return false
    end
    for id,row in pairs(prior) do
        local item=cur:get_all(cfg,id)
        if item and not next_rules[id] then
            local published=defaults(row)
            local clean=item['.type']=='shunt_rules' and not preserve_position[id] and not references(row,destinations[row.outbound]) and
                cur:get(cfg,shunt,id)==destinations[row.outbound]
            for k,v in pairs(item) do if k:sub(1,1)~='.' and v~=published[k] then clean=false end end
            for k,v in pairs(published) do if (item[k] or '')~=v then clean=false end end
            if clean then
                ledger[#ledger+1]={shunt,id,cur:get(cfg,shunt,id),false}
                assert(cur:delete(cfg,shunt,id)); assert(cur:delete(cfg,id))
                edited=edited+1; retired[id]=true
            else
                print('Retained locally customized retired policy: '..id)
            end
        end
    end
    local function active_common(id)
        return prior[id] and next_rules[id] and cur:get(cfg,id)=='shunt_rules' and cur:get(cfg,id,'group')=='CN'
    end
    local before=managed_sequence(prior_order,active_common)
    local after=managed_sequence(next_order,active_common)
    local upstream_reordered=table.concat(before,' ')~=table.concat(after,' ')
    local indices=section_indices(cur)
    local last=-1
    for _,pos in ipairs(positions) do
        local a=anchors[pos]
        assert(cur:get(cfg,a)=='shunt_rules' and cur:get(cfg,a,'group')=='CN' and indices[a]>last,'Missing, foreign or reordered anchor: '..a)
        last=indices[a]
    end
    if upstream_reordered then
        last=-1
        for _,id in ipairs(before) do
            assert(indices[id]>last,'Published priority conflicts with a local reorder near '..id..'; review before updating')
            last=indices[id]
        end
    end
    for _,row in ipairs(next_order) do
        local id=row.id
        if not prior[id] then
            if cur:get(cfg,id) then
                assert(old_catalog[id] and cur:get(cfg,id)=='shunt_rules' and cur:get(cfg,id,'group')=='CN','New base policy collides with a local section: '..id)
            else
                assert(not references(row,nil),'New base policy collides with a local shunt option: '..id)
                add_rule(cur,row,shunt); edited=edited+1; inserted[id]=true
            end
        elseif cur:get(cfg,id) then
            assert(cur:get(cfg,id)=='shunt_rules' and cur:get(cfg,id,'group')=='CN','Managed section changed type or group: '..id)
            local old_dest,new_dest=destinations[prior[id].outbound],assert(destinations[row.outbound])
            if old_dest~=new_dest and cur:get(cfg,shunt,id)==old_dest then
                assert(cur:set(cfg,shunt,id,new_dest));ledger[#ledger+1]={shunt,id,old_dest,new_dest};edited=edited+1
            end
        end
    end
    local expected=managed_sequence(next_order,function(id) return cur:get(cfg,id)=='shunt_rules' end)
    local next_id
    for i=#expected,1,-1 do
        local id=expected[i]
        if next_rules[id] and (inserted[id] or upstream_reordered) then
            indices=section_indices(cur)
            local p,q=indices[id],assert(indices[next_id])
            -- Keep unrelated rows in their current order. An insertion must precede
            -- its nearest published successor even when existing user rows intervene.
            local target=p>q and q or p
            if p<q and upstream_reordered then
                -- Move right only past misplaced managed rows. Local rows
                -- after the last inversion already have the right priority.
                for _,key in ipairs(expected) do
                    local at=indices[key]
                    if at>target and at<q then target=at end
                end
            end
            if target~=p then
                if not inserted[id] then
                    for other,n in pairs(indices) do
                        if n>=math.min(p,target) and n<=math.max(p,target) and other~=id and
                                not next_rules[other] and other~='PfEduDirect' and other~='PfCnSupplement' and other~='PfAdsSafe' and
                                cur:get(cfg,other)=='shunt_rules' and cur:get(cfg,other,'group')=='CN' then
                            local anchor=false;for _,a in pairs(anchors) do if a==other then anchor=true;break end end
                            if not anchor then
                                for _,s in ipairs(shunts) do
                                    assert(not s[other],'Published priority crosses a locally assigned rule: '..other)
                                end
                            end
                        end
                    end
                end
                assert(cur:reorder(cfg,id,target));edited=edited+1
            end
        end
        next_id=id
    end
    -- Re-anchor only stock positions after a published order change.
    if upstream_reordered or next(inserted) or next(retired) then
        local function place(id,anchor,offset)
            local n=section_indices(cur)
            if not stock_position[id] or not n[id] or not n[anchor] then return end
            local at=n[anchor]+offset
            if n[id]<n[anchor] then at=at-1 end
            if n[id]~=at then assert(cur:reorder(cfg,id,at));edited=edited+1 end
        end
        place('PfEduDirect',campus_anchor(section_indices(cur)),1);place('PfAdsSafe','PfEduDirect',1)
        place('PfCnSupplement','CN',0)
    end
    return edited
end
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
    local cutoff=os.getenv('RR_RELEASE_AFTER')
    local until_time=os.getenv('RR_RELEASE_BEFORE')
    if cutoff or until_time then
        -- Use GitHub publication time. The upstream GeoSite timestamp in
        -- the tag may lag this build and must not decide freshness.
        local boundary='^%d%d%d%d%-%d%d%-%d%dT22:53:00Z$'
        assert(cutoff and until_time and cutoff:match(boundary) and until_time:match(boundary)
            and cutoff<until_time, 'Invalid daily release window')
        assert(type(j.published_at)=='string' and j.published_at:match('^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$')
            and j.published_at>=cutoff and j.published_at<until_time,'Release outside the due window')
    end
    local tag = assert(j.tag_name)
    assert(#tag==31 and tag:match('^rules%-%d%d%d%d%d%d%d%d%d%d%d%d%-[a-f0-9]+$'))
    -- The online updater supplies its local bundle validator. Check the
    -- whole publication on each route before accepting the API response.
    if arg[3] then
        local admit=assert(loadfile(arg[3]))('publication')
        admit(j,tag)
    end
    local base = 'https://github.com/Ghostdehole/routing-rules/releases/download/' .. tag .. '/'
    local assets, wanted = {}, {}
    for _,n in ipairs(names) do wanted[n]=true end
    for _, x in ipairs(j.assets or {}) do
        if wanted[x.name] then
            assert(not assets[x.name] and x.state == 'uploaded' and x.browser_download_url == base .. x.name)
            local sha = (type(x.digest) == 'string' and x.digest:match('^sha256:([0-9a-f]+)$'))
            assert(sha and #sha == 64 and x.size >= 5 and x.size < 100000000 and x.size==math.floor(x.size))
            assets[x.name] = string.format('%s %d %s', sha, x.size, x.name)
        end
    end
    print(tag)
    for _, name in ipairs(names) do print((assert(assets[name], name))) end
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
    local ledger={}
    if arg[6]=='update' then changes=update_policy(cur,arg[4],arg[5],old,ledger) end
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
    if arg[7] then
        local f=assert(io.open(arg[7],'wb'));f:write(json.stringify(ledger));assert(f:close())
    end
    print('Existing managed rule fields refreshed: '..changes)
elseif command == 'swap' then
    assert(os.rename(arg[2],arg[3]))
elseif command == 'selections' then
    local uci=require('uci')
    local old,current=uci.cursor(arg[2],arg[4]),uci.cursor(arg[3],arg[4])
    local options={'default_node','main_node','preproxy_enabled'}
    local allowed={}
    local ledger=arg[5] and io.open(arg[5],'rb')
    if ledger then
        for _,change in ipairs(assert(json.parse(ledger:read('*a')))) do
            allowed[change[1]..'/'..change[2]]=change
        end
        ledger:close()
    end
    old:foreach('passwall2','shunt_rules',function(r) options[#options+1]=r['.name'] end)
    local keys, assigned, shunts, managed=0,0,0,0
    old:foreach('passwall2','nodes',function(s)
        if s.protocol~='_shunt' then return end
        shunts=shunts+1
        local id=s['.name']
        assert(current:get('passwall2',id,'protocol')=='_shunt','an existing shunt node disappeared')
        for _,k in ipairs(options) do
            local v=current:get('passwall2',id,k)
            local planned=allowed[id..'/'..k]
            assert(s[k]==v or (planned and s[k]==planned[3] and (v or false)==planned[4]),'an existing egress selection changed: '..k)
            if s[k]~=v then managed=managed+1 end
            keys=keys+1
            if s[k] then assigned=assigned+1 end
        end
    end)
    assert(shunts>0)
    print(string.format('Verified %d original egress fields (%d configured, %d shunts, %d published default changes)',keys,assigned,shunts,managed))
elseif command=='references' then
    local cur=require('uci').cursor(arg[2],arg[3])
    local set={}
    local node
    cur:foreach('passwall2','global',function(g) assert(not node);node=cur:get_all('passwall2',g.node) end)
    assert(node and node.type=='sing-box' and node.protocol=='_shunt' and node.shunt_group=='CN','requires an active CN sing-box shunt')
    local owner
    cur:foreach('passwall2','global_rules',function(r)
        assert(not owner and r.geosite_update~='1' and r.geoip_update~='1','multiple Geo update owners')
        owner=r.v2ray_location_asset
        assert(owner=='/usr/share/routing-rules/current/','requires the managed Geo directory with its trailing slash')
    end)
    assert(owner,'missing Geo update owner')
    cur:foreach('passwall2','shunt_rules',function(r)
        if r.group~=node.shunt_group or not node[r['.name']] or node[r['.name']]=='' or not r.remarks then return end
        for _,key in ipairs({'domain_list','ip_list'}) do
            for text in (r[key] or ''):gmatch('[^\n\r]+') do
                text=text:match('^%s*(.-)%s*$')
                local kind,tag=text:match('^(geo%w+):([%w_!@.-]+)$')
                if text:match('^geosite:') or text:match('^geoip:') then assert(tag,'unrecognized Geo syntax') end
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
    local _,byid=catalogue(arg[5])
    local changed=false
    if cur:get(cfg,id) then
        local old=cur:get(cfg,id,'domain_list')
        assert(cur:get(cfg,id)=='shunt_rules' and cur:get(cfg,id,'group')=='CN' and (old==link or old==inert),'advertising section conflicts with custom configuration')
        if target~=old then assert(cur:set(cfg,id,'domain_list',target));changed=true end
    elseif status=='present' then
        local edu,i=nil,0
        cur:foreach(cfg,nil,function(s) if s['.name']=='PfEduDirect' then edu=i end;i=i+1 end)
        assert(edu,'missing education first-priority group')
        local shunt;cur:foreach(cfg,'global',function(s) shunt=s.node end)
        assert(shunt and cur:get(cfg,shunt,'protocol')=='_shunt')
        cur:set(cfg,id,'shunt_rules')
        cur:set(cfg,id,'group','CN')
        cur:set(cfg,id,'remarks',assert(byid[id],'missing published ad policy').label)
        cur:set(cfg,id,'domain_list',link)
        cur:set(cfg,shunt,id,'_blackhole')
        assert(cur:reorder(cfg,id,edu+1))
        changed=true
    end
    if priority_front(cur,byid) or changed then assert(cur:commit(cfg)) end
elseif command == 'semantic' then
    -- Return the ordered runtime identity without mutable service bookkeeping.
    local cur = require('uci').cursor(arg[2], arg[3])
    local count=0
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
        count=count+1
        print(s['.type'], s['.anonymous'] and '' or s['.name'])
        kv(s)
    end)
    assert(count>0,'cannot identify empty PassWall2 configuration')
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
        table.sort(entries,by_rank)
        for _,e in ipairs(entries) do
            if e.id~='PfAdsSafe' then
                add_rule(cur,e,shunt)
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
    local n=section_indices(cur)
    assert(cur:reorder(cfg,'PfEduDirect',n[campus_anchor(n)]+1))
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
    local rr2=dofile('/usr/libexec/routing-rules/engine/runtime.lua')
    if rr2.slot() then rr2.test(j);return end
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
