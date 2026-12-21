-- The journal contains only changes to fields owned by the subscription.
-- Never serialize the PassWall2 config, node details or unrelated settings.
local uci,json=require('uci'),require('luci.jsonc')
local cfg='passwall2'
local function snapshot(dir,delta)
    local cur=uci.cursor(dir,delta)
    local rows,indices,order,anon={},{},{},{}
    cur:foreach(cfg,nil,function(s)
        local id,kind=s['.name'],s['.type']
        if s['.anonymous'] then
            anon[kind]=(anon[kind] or 0)+1
            id='@'..kind..'['..anon[kind]..']'
        end
        assert(not rows[id]);rows[id]=s
        order[#order+1]=id;indices[id]=#order
    end)
    assert(#order>0)
    return cur,rows,indices,order
end
local anchors={CN=true,DirectFront=true,WorldFirst=true,ProxyFront=true}
local function managed(id)
    return type(id)=='string' and (anchors[id] or id:match('^Pf[%w_]+$'))
end
local keys={group=true,remarks=true,domain_list=true,ip_list=true}
local geo={v2ray_location_asset=true,geosite_url=true,geoip_url=true,geosite_update=true,geoip_update=true}
local function allowed(kind,id,key,row)
    if kind=='shunt_rules' then return managed(id) and keys[key] end
    if kind=='nodes' then return row and row.protocol=='_shunt' and managed(key) end
    return kind=='global_rules' and geo[key]
end
local function equal(a,b)
    if type(a)~='table' or type(b)~='table' then return a==b end
    if #a~=#b then return false end
    for i,k in ipairs(a) do if b[i]~=k then return false end end
    return true
end
local function difference(goal,other,delta)
    local _,want,positions,order=snapshot(goal,delta)
    local _,have,before,old=snapshot(other,delta)
    local patch={version=1,drop={},create={},set={},place={}}
    for _,id in ipairs(old) do
        if not want[id] then
            assert(managed(id) and have[id]['.type']=='shunt_rules','unexpected new section')
            table.insert(patch.drop,id)
        end
    end
    for _,id in ipairs(order) do
        local a,b=want[id],have[id]
        local kind=a['.type']
        if not b then
            assert(managed(id) and kind=='shunt_rules','unexpected deleted section')
            table.insert(patch.create,id)
            b={}
        else assert(kind==b['.type']) end
        if positions[id]~=before[id] and kind=='shunt_rules' and managed(id) then
            table.insert(patch.place,{id,positions[id]})
        end
        local function change(k)
            if k:sub(1,1)=='.' or equal(a[k],b[k]) then return end
            assert(allowed(kind,id,k,a),'unmanaged UCI change')
            assert(a[k]==nil or type(a[k])=='string')
            table.insert(patch.set,{id,k,a[k] or false})
        end
        for k in pairs(a) do change(k) end
        for k in pairs(b) do if a[k]==nil then change(k) end end
    end
    return patch
end
local function restore(dir,delta,patch)
    assert(patch.version==1)
    local cur,rows,_,order=snapshot(dir,delta)
    local remove={}
    for _,id in ipairs(patch.drop) do
        assert(managed(id) and rows[id]['.type']=='shunt_rules' and cur:delete(cfg,id))
        remove[id]=true;rows[id]=nil
    end
    local live={}
    for _,id in ipairs(order) do if not remove[id] then live[#live+1]=id end end
    for _,id in ipairs(patch.create) do
        assert(managed(id) and not rows[id] and cur:set(cfg,id,'shunt_rules'))
        rows[id]={['.type']='shunt_rules',['.name']=id}
        live[#live+1]=id
    end
    for _,item in ipairs(patch.set) do
        local id,k,v=unpack(item)
        local row=assert(rows[id])
        assert(allowed(row['.type'],id,k,row))
        if v==false then assert(cur:delete(cfg,row['.name'],k))
        else assert(type(v)=='string' and cur:set(cfg,row['.name'],k,v)) end
    end
    -- Only the positions of moved managed rows are recorded. Fill the gaps
    -- in original relative order, even across anonymous sections.
    local plan,moved={},{}
    for _,item in ipairs(patch.place) do
        local id,at=unpack(item)
        assert(managed(id) and rows[id]['.type']=='shunt_rules' and not moved[id])
        assert(type(at)=='number' and at==math.floor(at) and at>=1 and at<=#live and not plan[at])
        plan[at]=id;moved[id]=true
    end
    local nextpos=1
    for _,id in ipairs(live) do if not moved[id] then
        while plan[nextpos] do nextpos=nextpos+1 end
        plan[nextpos]=id
    end end
    for i,id in ipairs(plan) do
        if live[i]~=id then
            local n=i+1
            while n<=#live and live[n]~=id do n=n+1 end
            assert(n<=#live and cur:reorder(cfg,rows[id]['.name'],i-1))
            table.insert(live,i,table.remove(live,n))
        end
    end
    assert(cur:commit(cfg))
end
if arg[1]=='diff' then
    local data=assert(json.stringify(difference(arg[2],arg[3],arg[4])))
    assert(#data<=1048576)
    assert(io.write(data))
elseif arg[1]=='restore' then
    local f=assert(io.open(arg[4],'rb'))
    local data=f:read(1048577);f:close()
    assert(data and #data<=1048576)
    restore(arg[2],arg[3],assert(json.parse(data)))
else error('invalid recovery operation') end
