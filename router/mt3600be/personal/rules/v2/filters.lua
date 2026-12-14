-- Only three reviewed, domain-only packs. Never load executable code or
-- unrestricted names/URLs from a remote publication.
local j=require('luci.jsonc')
local function read(path)
    local f=assert(io.open(path,'rb')); local s=f:read(1048577); f:close()
    assert(s and #s<1048577,'oversized index');return s
end
local function hex(s,n)
    return type(s)=='string' and #s==n and s:match('^[a-f0-9]+$')
end
local function key(feed)
    local id=assert(feed.canonical_tag:match('^rules%-(%d%d%d%d%d%d%d%d%d%d%d%d%-%x+)$'))
    local prefix='feeds-v1-'..id..'-'
    assert(#id==25 and feed.feed_tag:sub(1,#prefix)==prefix and hex(feed.feed_tag:sub(#prefix+1),16))
    return id
end
local function bind(raw,feed)
    local x=assert(j.parse(raw))
    assert(x.schema==1 and x.scope=='sidecar' and x.enabled==false and x.adg_filter_bytes==0)
    assert(x.shard_limit_bytes==3145728 and x.tools['sing-box']=='1.14.9' and x.tools['sing-box-compat']=='1.14.7')
    for _,k in ipairs({'canonical_tag','feed_tag','client_checksums_sha256','data_checksums_sha256'}) do
        assert(feed[k] and x.core[k]==feed[k],'extension belongs to a different feed')
    end
    local p='extensions-v1-'..key(feed)..'-'
    assert(x.tag:sub(1,#p)==p and hex(x.tag:sub(#p+1),16))
    assert(x.pinned=='https://raw.githubusercontent.com/Ghostdehole/routing-rules/'..x.tag..'/')
    assert(x.download=='https://github.com/Ghostdehole/routing-rules/releases/download/'..x.tag..'/')
    -- The tag suffix hashes the compact, sorted index without these three fields.
    -- Preserve the exact bytes (including the original array/map distinction).
    local body=raw:gsub('\n$','')
    for _,k in ipairs({'tag','download','pinned'}) do
        local literal='"'..k..'":"'..x[k]..'",'
        local a,b=body:find(literal,1,true)
        assert(a and not body:find(literal,b+1,true))
        body=body:sub(1,a-1)..body:sub(b+1)
    end
    local life=x.groups['balanced-combined'].validity
    local function stamp(s) return #s==20 and s:match('^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$') end
    assert(life.timestamp_basis=='upstream_last_modified' and stamp(life.source_utc) and stamp(life.expires_utc)
        and life.source_utc<life.expires_utc and life.on_expiry[1]=='global-pro' and life.on_expiry[2]=='cn-app-lite')
    local now=os.date('!%Y-%m-%dT%H:%M:%SZ')
    local live=now>=life.source_utc and now<life.expires_utc
    local rows,total={},0
    for _,name in ipairs({'balanced-combined','global-pro','cn-app-lite'}) do
        local g=x.groups[name]
        assert(g.enabled==false and g.policy=='reject' and g.family=='filter' and g.part=='names')
        assert(#g.shards>0 and #g.shards<=32 and g.count>0)
        local bytes=0
        for i,shard in ipairs(g.shards) do
            local a=shard.files.srs
            local id=name..('-'..('%03d'):format(i))
            assert(shard.id==id and shard.part=='names' and a.path=='sing-box/'..id..'.srs')
            assert(hex(a.sha256,64) and a.bytes>3 and a.bytes<=3145728 and math.floor(a.bytes)==a.bytes)
            bytes=bytes+a.bytes
            rows[#rows+1]={name=id..'.srs',digest=a.sha256,bytes=a.bytes,
                active=(name=='balanced-combined')==live,tag='rrfilter.'..id}
        end
        assert(g.srs_bytes==bytes)
        total=total+bytes
    end
    assert(total<=12582912,'filter sidecar size exceeds budget')
    return x,body,rows,live
end
local function selected(dir,feed,observed)
    local x,_,rows,live=bind(read(dir..'/index.json'),feed)
    -- Only the read-only UI may report a still-loaded pre-expiry profile.
    -- Rendering, health checks and update validation always use the clock.
    local status=live and 'balanced' or 'no_tif'
    local swap=observed~=nil and observed~=live
    if swap then status=observed and 'expired_pending' or 'fresh_pending' end
    local out={}
    for _,r in ipairs(rows) do
        if r.active~=swap then out[#out+1]={tag=r.tag,path=dir..'/'..r.name} end
    end
    return out,status,x.groups['balanced-combined'].validity.expires_utc
end
if arg and arg[1]=='filter-plan' then
    local x,body,rows=bind(read(arg[2]),assert(j.parse(read(arg[3]))))
    local h=assert(io.open(arg[4],'wb'));assert(h:write(body));assert(h:close())
    print(x.tag)
    for _,r in ipairs(rows) do print(r.digest..' '..r.bytes..' '..r.name) end
elseif arg and arg[1]=='filter-key' then
    local feed=assert(j.parse(read(arg[2])));key(feed);print(feed.feed_tag)
else
    return {selected=selected,bind=bind,key=key}
end
