-- Exercise the shipped Lua sync with a private in-memory UCI cursor. No router
-- paths, nodes or config files are opened; the temporary directory is supplied.
local helper,tmp=assert(arg[1]),assert(arg[2])
local function copy(t)
    if type(t)~='table' then return t end
    local out={};for k,v in pairs(t) do out[k]=copy(v) end;return out
end
local objects,states={},{}
local function write(path,text)
    local f=assert(io.open(path,'wb'));f:write(text);f:close()
end
local olddir,newdir=tmp..'/old',tmp..'/new'
local function row(id,rank,pos,out)
    return {id=id,label=id,domains={'domain:'..id:lower()..'.invalid'},ips={},rank=rank,position=pos or 'before_proxyfront',outbound=out or 'default'}
end
local old={row('PfLocalDirect',1,'before_world','direct'),row('PfDomainsWorld',999,'before_cn'),
    row('PfWechat',2,'before_world','direct'),row('PfEducationBistu',3,'before_world','direct'),
    row('PfEducationChaoxing',4,'before_world','direct'),row('PfAdsSafe',10,'before_world','reject'),
    row('PfOld',2),row('PfCustomized',3),row('PfOtherShunt',4),row('PfFirst',5),row('PfSecond',6),row('PfChangedDefault',7)}
for i=1,40 do old[#old+1]=row('PfFill'..i,30+i) end
local nextset={}
for _,v in ipairs(old) do
    if v.id~='PfOld' and v.id~='PfCustomized' and v.id~='PfOtherShunt' then
        local n=copy(v)
        if n.id=='PfFirst' then n.rank=8;n.domains={'domain:published.invalid'};n.label='new label' end
        if n.id=='PfChangedDefault' then n.outbound='direct' end
        nextset[#nextset+1]=n
    end
end
nextset[#nextset+1]=row('PfNew',6.5)
local optional={}
for i=1,705 do optional[#optional+1]=row('PfOptional'..i,40+i) end
optional[#optional+1]=row('PfOptExample',5,'before_world','reject')
objects.old,objects.new,objects.optional=old,nextset,optional
write(olddir..'/policy.json','old'); write(newdir..'/policy.json','new')
write(olddir..'/catalog.json','optional');write(newdir..'/catalog.json','optional')
package.loaded['luci.jsonc']={
    parse=function(t) return assert(objects[t]) end,
    stringify=function(t) local key='snapshot'..tostring(t);objects[key]=copy(t);return key end
}
local function cursor(name)
    local state=assert(states[name]);local c={}
    function c:get(_,id,k) local s=state.rows[id];return s and s[k or '.type'] end
    function c:get_all(_,id) return state.rows[id] and copy(state.rows[id]) end
    function c:set(...)
        local count=select('#',...)
        assert(count==3 or count==4,'invalid UCI set argument count')
        local _,id,k,v=...
        if count==4 then assert(v~=nil and state.rows[id]);state.rows[id][k]=v
        elseif not state.rows[id] then state.rows[id]={['.type']=k,['.name']=id};state.order[#state.order+1]=id end
        return true
    end
    function c:delete(_,id,k)
        if k then state.rows[id][k]=nil
        else state.rows[id]=nil;for i,s in ipairs(state.order) do if s==id then table.remove(state.order,i);break end end end
        return true
    end
    function c:reorder(_,id,zero)
        assert(zero>=0 and zero<#state.order)
        for i,s in ipairs(state.order) do if s==id then table.remove(state.order,i);break end end
        table.insert(state.order,zero+1,id);return true
    end
    function c:foreach(_,kind,visit)
        for _,id in ipairs(state.order) do
            local s=state.rows[id]
            if (not kind or kind==s['.type']) and visit(copy(s))==false then break end
        end
    end
    function c:commit() return true end
    return c
end
package.loaded.uci={cursor=cursor}
local function run(...)
    _G.arg={...};return assert(loadfile(helper))()
end
local function init(name,dir)
    states[name]={order={},rows={}}
    local c=cursor(name)
    for _,s in ipairs({{'G','global'},{'R','global_rules'},{'Shunt','nodes'},{'Other','nodes'},{'MyNode','nodes'}}) do c:set('',s[1],s[2]) end
    for _,s in ipairs({'Shunt','Other'}) do c:set('',s,'protocol','_shunt');c:set('',s,'shunt_group','CN');c:set('',s,'default_node','MyNode') end
    c:set('','G','node','Shunt');c:set('','MyNode','protocol','hysteria2');c:set('','MyNode','local_option','placeholder');c:set('','Shunt','extra_option','keep')
    run('config',name,'unused',dir);return c
end
local function order(name,include)
    local r={};for _,id in ipairs(states[name].order) do if not include or include(id) then r[#r+1]=id end end;return table.concat(r,' ')
end
local function upgrade(name)
    run('sync',name,'unused',olddir,newdir,'update',tmp..'/delta')
end
local original=init('initial',olddir)
local function ads(name,dir)
    run('ads',name,'unused','present',dir)
end
local function position(name,id)
    for i,s in ipairs(states[name].order) do if s==id then return i-1 end end
end
local function front(name)
    return order(name,function(id) return id=='PfLocalDirect' or id=='PfEduDirect' or
        id=='PfAdsSafe' or id=='PfWechat' or id:match('^PfEducation') or id=='PfOptExample' end)
end
local expected='PfLocalDirect PfWechat PfEduDirect PfEducationBistu PfEducationChaoxing PfAdsSafe'
local lead=init('lead',olddir)
ads('lead',olddir)
assert(front('lead')==expected,'new install must protect WeChat before school, then ads')
local function legacy(name)
    states[name]=copy(states.lead)
    local u=cursor(name)
    u:reorder('','PfEduDirect',position(name,'PfLocalDirect')+1)
    u:reorder('','PfAdsSafe',position(name,'PfEduDirect')+1)
    return u
end
local upgraded=legacy('upgraded')
upgrade('upgraded');ads('upgraded',newdir)
assert(front('upgraded')==expected,'upgrade restores the managed prefix')
local once=order('upgraded')
ads('upgraded',newdir)
assert(order('upgraded')==once,'repeat must not churn UCI order')
local earlier=legacy('earlier')
earlier:delete('','PfEducationBistu');earlier:delete('','PfEducationChaoxing')
earlier:set('','PfOptExample','shunt_rules');earlier:set('','PfOptExample','group','CN')
earlier:set('','Shunt','PfOptExample','_blackhole')
earlier:set('','Shunt','PfSecond','MyNode')
earlier:reorder('','PfOptExample',position('earlier','PfAdsSafe'))
ads('earlier',olddir)
assert(front('earlier')=='PfLocalDirect PfWechat PfEduDirect PfOptExample PfAdsSafe')
assert(earlier:get('','Shunt','PfSecond')=='MyNode' and earlier:get('','Shunt','PfOptExample')=='_blackhole')
local custom=legacy('owner')
custom:set('','MyRule','shunt_rules');custom:set('','MyRule','group','CN')
custom:reorder('','MyRule',position('owner','PfWechat'))
local owner=order('owner')
ads('owner',olddir)
assert(order('owner')==owner,'never cross an unrecognised local selector')
assert(not pcall(original.set,original,'passwall2','Shunt','PfOld','_default','extra'),
    'the native UCI binding rejects surplus arguments')
init('clean',newdir)
states.plain=copy(states.initial);upgrade('plain')
assert(order('clean')==order('plain'),'fresh and upgraded ordering must agree')
for _,s in ipairs(states.clean.order) do
    for k,v in pairs(states.clean.rows[s]) do assert(states.plain.rows[s][k]==v,s..'/'..k) end
    for k,v in pairs(states.plain.rows[s]) do assert(states.clean.rows[s][k]==v,s..'/'..k) end
end
run('selections','initial','plain','unused',tmp..'/delta')
do
    -- The flash journal must undo a real subscription sync without
    -- including an unchanged node, a password or the whole configuration.
    local undo=helper:gsub('release%-helper%.lua$','engine/undo.lua')
    local function replay(...)
        _G.arg={...}
        return assert(loadfile(undo))()
    end
    local function reverse(before,after)
        local saved,token=io.write
        io.write=function(k) token=k;return true end
        local ok,reason=pcall(replay,'diff',before,after,'unused')
        io.write=saved
        assert(ok,reason)
        write(tmp..'/undo',token)
        local patch=assert(objects[token])
        for _,item in ipairs(patch.set) do
            assert(item[1]~='MyNode' and item[3]~='placeholder')
        end
        states.proof=copy(states[after])
        replay('restore','proof','unused',tmp..'/undo')
        assert(order('proof')==order(before))
        for _,id in ipairs(states.proof.order) do
            local a,b=states[before].rows[id],states.proof.rows[id]
            for k,v in pairs(a) do assert(v==b[k],id..'/'..k) end
            for k,v in pairs(b) do assert(v==a[k],id..'/'..k) end
        end
    end
    reverse('initial','plain')
    reverse('plain','initial')
    states.before=copy(states.initial)
    states.before.rows.R['.anonymous']=true
    states.after=copy(states.before)
    cursor('after'):set('','R','v2ray_location_asset','/usr/share/v2ray/')
    reverse('before','after')
    cursor('after'):set('','MyNode','local_option','changed')
    assert(not pcall(replay,'diff','before','after','unused'))
    print('PASS managed UCI recovery, anonymous sections and rejection of unrelated node changes')
end
local c=original
c:set('','Shunt','PfCustomized','MyNode');c:set('','Other','PfOtherShunt','MyNode')
c:set('','PfFirst','domain_list','domain:owner.invalid')
c:set('','Shunt','PfSecond','MyNode');c:set('','Shunt','PfSecond_proxy_tag','MyNode')
c:set('','PfOptional3','shunt_rules');c:set('','PfOptional3','group','CN')
c:set('','PfOptional3','domain_list','domain:optional.invalid');c:set('','Shunt','PfOptional3','MyNode')
c:set('','Shunt','another_custom_option','keep');states.custom=copy(states.initial)
upgrade('custom');run('selections','initial','custom','unused',tmp..'/delta')
c=cursor('custom')
assert(c:get('','PfFirst','domain_list')=='domain:owner.invalid' and c:get('','PfFirst','remarks')=='new label')
assert(c:get('','Shunt','PfSecond')=='MyNode' and c:get('','Shunt','PfSecond_proxy_tag')=='MyNode')
assert(c:get('','PfCustomized') and c:get('','PfOtherShunt') and c:get('','PfOptional3','domain_list')=='domain:optional.invalid')
assert(c:get('','Shunt','another_custom_option')=='keep' and c:get('','MyNode','local_option')=='placeholder')
assert(not c:get('','PfOld') and c:get('','Shunt','PfNew')=='_default')
states.collide=copy(states.initial);cursor('collide'):set('','PfNew','nodes')
assert(not pcall(upgrade,'collide'),'unmanaged collisions must stop')
states.priority=copy(states.initial);cursor('priority'):reorder('','PfSecond',0)
assert(not pcall(upgrade,'priority'),'conflicting priority changes must stop')
states.cross=copy(states.initial)
local cross=cursor('cross')
local before_second
for n,id in ipairs(states.cross.order) do if id=='PfSecond' then before_second=n-1 end end
cross:reorder('','PfOptional3',before_second)
assert(not pcall(upgrade,'cross'),'publishing cannot silently cross an assigned custom policy')
-- First moves behind Second and ChangedDefault. Local choices immediately
-- AFTER that span must stay put, even across an insert and a retirement.
states.trailing=copy(states.initial)
local tail=cursor('trailing')
local after=position('trailing','PfChangedDefault')+1
tail:reorder('','PfOptional3',after)
tail:set('','PfOptional4','shunt_rules');tail:set('','PfOptional4','group','CN')
tail:set('','Other','PfOptional4','MyNode')
tail:reorder('','PfOptional4',after+1)
upgrade('trailing')
local first=position('trailing','PfFirst')
assert(position('trailing','PfSecond')<first and position('trailing','PfChangedDefault')==first-1)
assert(position('trailing','PfOptional3')==first+1 and position('trailing','PfOptional4')==first+2)
assert(tail:get('','Shunt','PfOptional3')=='MyNode' and tail:get('','Other','PfOptional4')=='MyNode')
local settled=order('trailing')
run('sync','trailing','unused',newdir,newdir,'update',tmp..'/delta')
assert(order('trailing')==settled,'a repeated update must not churn the local order')
states.refs=copy(states.initial)
local refs=cursor('refs')
refs:set('','Shunt','type','sing-box')
refs:set('','PfFirst','domain_list','geosite:google')
refs:set('','Shunt','PfFirst','_default')
run('references','refs','unused')
for _,field in ipairs({'geosite_update','geoip_update'}) do
    refs:set('','R',field,'1')
    assert(not pcall(run,'references','refs','unused'),'multiple Geo update owners')
    refs:set('','R',field,'0')
end
refs:set('','R','v2ray_location_asset','/usr/share/routing-rules/current')
assert(not pcall(run,'references','refs','unused'),'a missing slash changes the directory seen by PW2')
refs:set('','R','v2ray_location_asset','/usr/share/routing-rules/current/')
refs:set('','Shunt','type','Xray')
assert(not pcall(run,'references','refs','unused'),'primary changed while checking')
print('PASS additions, withdrawal, rank changes, default migration, fresh/upgrade parity, custom fields, shunt selection, optional services, and conflicts')

-- Exercise the real GitHub release admission path. Use an unrelated upstream
-- tag so that a client comparing tag dates instead of publication times fails.
do
    local start,stop='2026-12-31T22:53:00Z','2027-01-01T22:53:00Z'
    local tag='rules-202612302200-123456abcdef'
    local release={draft=false,prerelease=false,tag_name=tag,assets={}}
    for _,name in ipairs({'geosite.dat','geoip.dat','cn-supplement.srs','education-direct.srs','catalog.json','policy.json','ads.srs'}) do
        table.insert(release.assets,{name=name,state='uploaded',size=64,digest='sha256:'..string.rep('a',64),
            browser_download_url='https://github.com/Ghostdehole/routing-rules/releases/download/'..tag..'/'..name})
    end
    objects.release=release
    local path=tmp..'/metadata'
    write(path,'release')
    local getenv,output=os.getenv,print
    local function accepts(when,lower,upper)
        release.published_at=when
        local env={RR_RELEASE_AFTER=lower,RR_RELEASE_BEFORE=upper}
        os.getenv=function(k) return env[k] end
        print=function() end
        local ok=pcall(run,'manifest',path)
        os.getenv,print=getenv,output
        return ok
    end
    assert(not accepts('2026-12-31T22:52:59Z',start,stop))
    assert(accepts(start,start,stop))
    assert(accepts('2027-01-01T00:10:00Z',start,stop),'08:10 Beijing must qualify at 14:00')
    assert(accepts('2027-01-01T11:12:24Z',start,stop),'late publication')
    assert(accepts('2027-01-01T22:52:59Z',start,stop))
    assert(not accepts(stop,start,stop),'next batch must wait until its own 14:00')
    assert(not accepts('2027-01-01T23:10:00Z',start,stop))
    assert(not accepts(nil,start,stop))
    assert(not accepts(start,start,nil) and not accepts(start,nil,stop))
    assert(not accepts(start,stop,start) and not accepts(start,'bad',stop))
    assert(accepts(stop,nil,nil),'manual updates remain available')
    release.draft=true
    assert(not accepts(start,start,stop) and not accepts(start,nil,nil))
    print('PASS scheduled publication window, manual checks and draft rejection')
end
