-- Two independently selected, domain-only profiles. Never load executable code or
-- unrestricted names/URLs from a remote publication.
local j=require('luci.jsonc')
local function read(path)
    local f=assert(io.open(path,'rb')); local s=f:read(1048577); f:close()
    assert(s and #s<1048577,'oversized index');return s
end
local function hex(s,n)
    return type(s)=='string' and #s==n and s:match('^[a-f0-9]+$')
end
local function fixed_size(t,n)
    assert(type(t)=='table')
    for _ in pairs(t) do n=n-1 end
    assert(n==0,'unexpected ad guard fields')
end
local function bounded_integer(n,max)
    return type(n)=='number' and n>=1 and n<=max and math.floor(n)==n
end
-- Mirror the publisher's require_guards contract. Only the SRS files are
-- downloaded, but the edition must describe the same two predicates in all
-- three formats. No other group may supply alternative guard bindings.
local function ad_plan(groups,rows,scope)
    local first=groups['balanced-combined']
    local profiles={'balanced-combined','cn-app-lite','global-pro','global-pro-plus'}
    fixed_size(first.ad_guard_for,#profiles)
    for i,name in ipairs(profiles) do
        local g=assert(groups[name])
        assert(first.ad_guard_for[i]==name and g.family=='filter' and g.part=='names' and g.policy=='reject')
        scope[name]=true
    end
    for name,g in pairs(groups) do
        assert(name=='balanced-combined' or (g.ad_guards==nil and g.ad_guard_for==nil))
    end
    local total=0
    fixed_size(first.ad_guards,2)
    for i,id in ipairs({'ad-guard-cn','ad-guard-world'}) do
        local g=first.ad_guards[i]
        fixed_size(g,4)
        assert(g.id==id and g.part=='names' and bounded_integer(g.count,2048))
        fixed_size(g.files,3)
        local paths={['sing-box']='sing-box/'..id..'.json',srs='sing-box/'..id..'.srs',
                     mrs='mrs/'..id..'.domain.mrs'}
        for fmt,path in pairs(paths) do
            local a=g.files[fmt]
            assert(a.path==path and hex(a.sha256,64) and bounded_integer(a.bytes,3145728))
            assert(i==1 or a.sha256~=first.ad_guards[1].files[fmt].sha256,'duplicate ad guard')
        end
        local a=g.files.srs
        assert(a.bytes>3)
        rows[#rows+1]={name=id..'.srs',tag='rrfilter.'..id,bytes=a.bytes,digest=a.sha256,guard=true}
        total=total+a.bytes
    end
    return total
end
local function key(feed)
    local id=assert(feed.canonical_tag:match('^rules%-(%d%d%d%d%d%d%d%d%d%d%d%d%-%x+)$'))
    local prefix=(feed.feed_tag:match('^feeds%-v1%-') and 'feeds-v1-' or 'feeds-')..id..'-'
    assert(#id==25 and feed.feed_tag:sub(1,#prefix)==prefix and hex(feed.feed_tag:sub(#prefix+1),16))
    return id
end
-- Calculate UTC seconds without depending on the router's timezone or DST.
local function utc(s)
    local y,m,d,h,n,t=s:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)Z$')
    y,m,d,h,n,t=tonumber(y),tonumber(m),tonumber(d),tonumber(h),tonumber(n),tonumber(t)
    assert(y and y>=2020 and y<2100 and m>0 and m<=12 and h<24 and n<60 and t<60)
    local md={31,y%4==0 and 29 or 28,31,30,31,30,31,31,30,31,30,31}
    assert(d>0 and d<=md[m])
    local days=y*365+math.floor((y-1)/4)+d
    for i=1,m-1 do days=days+md[i] end
    return ((days*24+h)*60+n)*60+t
end
local function bind(raw,feed,profile)
    assert(profile==nil or profile=='filters' or profile=='phishing')
    local phishing=profile=='phishing'
    local x=assert(j.parse(raw))
    assert(x.schema==1 and x.scope=='sidecar' and x.enabled==false and x.adg_filter_bytes==0)
    assert(x.shard_limit_bytes==3145728 and x.tools['sing-box']=='1.14.9' and x.tools['sing-box-compat']=='1.14.7')
    for _,k in ipairs({'canonical_tag','feed_tag','client_checksums_sha256','data_checksums_sha256'}) do
        assert(feed[k] and x.core[k]==feed[k],'extension belongs to a different feed')
    end
    local previous=feed.feed_tag:match('^feeds%-v1%-')~=nil
    local p=(previous and 'extensions-v1-' or 'extensions-')..key(feed)..'-'
    assert(x.tag:sub(1,#p)==p and hex(x.tag:sub(#p+1),16))
    assert(x.pinned=='https://raw.githubusercontent.com/Ghostdehole/routing-rules/'..x.tag..'/')
    assert(x.download=='https://github.com/Ghostdehole/routing-rules/releases/download/'..
        (previous and x.tag or feed.canonical_tag)..'/')
    -- The tag suffix hashes the compact, sorted index without these three fields.
    -- Preserve the exact bytes (including the original array/map distinction).
    local body=raw:gsub('\n$','')
    for _,k in ipairs({'tag','download','pinned'}) do
        local literal='"'..k..'":"'..x[k]..'",'
        local a,b=body:find(literal,1,true)
        assert(a and not body:find(literal,b+1,true))
        body=body:sub(1,a-1)..body:sub(b+1)
    end
    local names=phishing and {'phishing-active'} or {'balanced-combined','global-pro','cn-app-lite'}
    local first=assert(x.groups[names[1]],'profile not published with this release')
    local life=first.validity
    local start,stop=utc(life.source_utc),utc(life.expires_utc)
    if phishing then
        assert(first.source=='pd/dns/content_active.txt' and life.timestamp_basis=='last_file_commit'
            and stop-start==48*3600 and utc(life.refresh_utc)-start==8*3600 and next(life.on_expiry)==nil)
    else
        assert(life.timestamp_basis=='upstream_last_modified' and stop>start
            and life.on_expiry[1]=='global-pro' and life.on_expiry[2]=='cn-app-lite')
    end
    local now=os.date('!%Y-%m-%dT%H:%M:%SZ')
    local live=now>=life.source_utc and now<life.expires_utc
    local rows,total={},0
    local scope={}
    -- All host sets and their applicability are supplied by the same sealed
    -- edition. A guard can only negate advertising, never the phishing pack.
    if not previous and not phishing then
        total=ad_plan(x.groups,rows,scope)
    end
    for _,name in ipairs(names) do
        local g=x.groups[name]
        assert(g.enabled==false and g.policy=='reject' and g.family=='filter' and g.part=='names')
        assert(#g.shards>0 and #g.shards<=32 and g.count>0)
        local bytes,count=0,0
        for i,shard in ipairs(g.shards) do
            local a=shard.files.srs
            local id=name..('-'..('%03d'):format(i))
            assert(shard.id==id and shard.part=='names' and a.path=='sing-box/'..id..'.srs')
            assert(hex(a.sha256,64) and a.bytes>3 and a.bytes<=3145728 and math.floor(a.bytes)==a.bytes)
            bytes=bytes+a.bytes
            if phishing then
                assert(shard.count>0 and shard.count==math.floor(shard.count))
                count=count+shard.count
            end
            rows[#rows+1]={name=id..'.srs',digest=a.sha256,bytes=a.bytes,
                active=(name==names[1])==live,tag='rrfilter.'..id,guarded=scope[name]}
        end
        assert(g.srs_bytes==bytes and (not phishing or g.count==count))
        total=total+bytes
    end
    assert(total<=12582912,'filter sidecar size exceeds budget')
    return x,body,rows,live
end
local function selected(dir,feed,observed,profile)
    local x,_,rows,live=bind(read(dir..'/index.json'),feed,profile)
    -- Only the read-only UI may report a still-loaded pre-expiry profile.
    -- Rendering, health checks and update validation always use the clock.
    local phishing=profile=='phishing'
    local first=x.groups[phishing and 'phishing-active' or 'balanced-combined']
    local status=live and 'balanced' or 'no_tif'
    if phishing then status=live and 'active' or 'expired' end
    local swap=observed~=nil and observed~=live
    if swap then status=observed and 'expired_pending' or 'fresh_pending' end
    local out={}
    for _,r in ipairs(rows) do
        if r.guard or r.active~=swap then
            out[#out+1]={tag=r.tag,path=dir..'/'..r.name,guard=r.guard,guarded=r.guarded}
        end
    end
    return out,status,first.validity.expires_utc,first.count
end
if arg and arg[1]=='filter-plan' then
    local x,body,rows=bind(read(arg[2]),assert(j.parse(read(arg[3]))),arg[5])
    local h=assert(io.open(arg[4],'wb'));assert(h:write(body));assert(h:close())
    print(x.tag)
    for _,r in ipairs(rows) do print(r.digest..' '..r.bytes..' '..r.name) end
elseif arg and arg[1]=='filter-fresh' then
    local _,_,_,live=bind(read(arg[2]),assert(j.parse(read(arg[3]))),'phishing')
    assert(live,'update the matching phishing feed before enabling')
elseif arg and arg[1]=='filter-key' then
    local feed=assert(j.parse(read(arg[2])));key(feed);print(feed.feed_tag)
else
    return {selected=selected,bind=bind,key=key}
end
