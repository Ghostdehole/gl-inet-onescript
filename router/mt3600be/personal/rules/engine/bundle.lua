-- MT3600BE. Inspect inert data only. No path or command is taken from a tar entry.
local json = require('luci.jsonc')
local function read(f)
    local h=assert(io.open(f,'rb')); local s=h:read('*a'); h:close(); return s
end
local function loadfile_json(p)
    local j=assert(json.parse(read(p))); assert(type(j)=='table'); return j
end
local function hex(s) return type(s)=='string' and #s==64 and s:match('^[a-f0-9]+$') end
local function core(s)
    return type(s)=='string' and #s==31 and s:match('^rules%-%d%d%d%d%d%d%d%d%d%d%d%d%-%x+$')
end
local function num(x,lo,hi)
    return type(x)=='number' and x==math.floor(x) and x>=lo and x<=hi
end
-- Match routing_rules.delivery.publish.asset_name and the three namespaces
-- in checked_receipt. Some reports intentionally share a public filename.
local required={
    core={'SHA256SUMS','NOTICES.txt','manifest.json','catalog.json','policy.json','geosite.dat','geoip.dat',
        'tag-index.json','platform-coverage.json','universities-coverage.json','universities-coverage.md',
        'ads.json','ads.srs','cn-supplement.json','cn-supplement.srs','education-direct.json','education-direct.srs'},
    feed={'SHA256SUMS','NOTICES.txt','coverage.json','router.tar.gz','router-manifest.json'},
    extensions={'SHA256SUMS','NOTICES.txt','index.json'}
}
local function public_name(scope,name)
    assert(name:match('^[%w][%w_.%-]+$'),'invalid attachment name')
    if scope=='feed' and (name=='SHA256SUMS' or name=='NOTICES.txt') then return 'feed-'..name end
    if scope=='extensions' and name~='clients.tar.gz' and name~='source.tar.gz' then return 'extensions-'..name end
    return name
end
local function publication(j,tag)
    assert(core(tag) and j.tag_name==tag and j.draft==false and j.prerelease==false)
    -- Match the publisher's checked_receipt contract. Local slots do not
    -- need GitHub metadata to boot or roll back offline.
    local target=j.target_commitish
    assert(type(target)=='string' and #target==40 and target:match('^[a-f0-9]+$'),
        'invalid release target commit')
    local base='https://github.com/Ghostdehole/routing-rules/releases/download/'..tag..'/'
    local digests,bytes={},nil
    assert(#j.assets>0 and #j.assets<=64,'unexpected release size')
    for _,a in ipairs(j.assets) do
        local name=a.name
        local digest=type(a.digest)=='string' and a.digest:match('^sha256:([a-f0-9]+)$')
        assert(name:match('^[%w][%w_.%-]+$') and not digests[name] and a.state=='uploaded' and num(a.size,1,268435455)
            and a.browser_download_url==base..name and hex(digest),'invalid release asset')
        digests[name]=digest
        if name=='release.json' then bytes=a.size end
    end
    assert(num(bytes,1,1048576))
    for scope,names in pairs(required) do
        for _,name in ipairs(names) do assert(digests[public_name(scope,name)],'missing '..name) end
    end
    assert(digests['subscriptions.html'] and digests.SHA256SUMS:sub(1,12)==tag:sub(-12),'incorrect release tag or index')
    return digests,bytes
end
-- Called from release-helper.lua with the already parsed response.
if ...=='publication' then return publication end
local function check_files(files,digests)
    local listed={['subscriptions.html']=true}
    for scope,assets in pairs(files) do
        assert(required[scope],'unknown release scope')
        local count=0
        for name,public in pairs(assets) do
            assert(public==public_name(scope,name) and digests[public],'incorrect attachment mapping')
            listed[public]=true
            count=count+1
        end
        if scope=='core' then assert(count==#required.core,'unexpected canonical assets') end
    end
    for scope,names in pairs(required) do
        for _,name in ipairs(names) do assert(files[scope][name],'missing '..scope..' attachment') end
    end
    for name in pairs(digests) do assert(listed[name],'unlisted release attachment') end
end
-- Bind one release to both immutable data trees. Never follow a URL from the receipt.
local function receipt(meta,tag,path)
    local j=loadfile_json(meta)
    local digests,bytes=publication(j,tag)
    if not path then print(digests['release.json']..' '..string.format('%d',bytes));return end
    local r=loadfile_json(path)
    local refs=r.refs
    assert(r.schema==1 and refs.canonical==tag and hex(refs.feed_index_sha256)
        and hex(refs.extensions_index_sha256))
    assert(j.target_commitish==refs.commit,'release target and receipt commits differ')
    for _,key in ipairs({'feed','extensions'}) do
        local prefix=(key=='feed' and 'feeds-' or 'extensions-')..tag:sub(7)..'-'
        local ref=refs[key]
        assert(#ref==#prefix+16 and ref:sub(1,#prefix)==prefix and ref:sub(-16):match('^[a-f0-9]+$'))
    end
    digests['release.json']=nil
    check_files(r.files,digests)
    for name,digest in pairs(digests) do assert(r.sha256[name]==digest,'asset not sealed') end
    for name,digest in pairs(r.sha256) do assert(digests[name]==digest,'missing release asset') end
    assert(digests['extensions-index.json']==refs.extensions_index_sha256
        and digests['router-manifest.json'] and digests['router.tar.gz'] and digests['feed-SHA256SUMS'])
    print(table.concat({refs.feed,refs.feed_index_sha256,refs.extensions,
                        refs.extensions_index_sha256,digests['feed-SHA256SUMS'],
                        digests['router-manifest.json'],digests['router.tar.gz']},' '))
end
local function checkindex(p,tag)
    local j=loadfile_json(p)
    assert(core(tag) and j.schema==1 and j.canonical_tag==tag,'feed and canonical release differ')
    -- Existing on-device receipts remain readable for an interrupted migration.
    -- Never accept the former format from the network.
    local old=j.v2=='v2/manifest.json' and not j.manifest
    local expected=(old and 'feeds-v1-' or 'feeds-')..tag:sub(7)..'-'
    assert(j.feed_tag:sub(1,#expected)==expected and #j.feed_tag==#expected+16
        and j.feed_tag:sub(-16):match('^[0-9a-f]+$'),'invalid feed name')
    assert(hex(j.client_checksums_sha256) and hex(j.data_checksums_sha256))
    assert(j.counts.client_groups>=1100)
    assert((old and arg[4]~='fetch') or (not j.v2 and j.manifest=='manifest.json'
        and j.router_manifest=='router-manifest.json' and j.data_checksums=='feed-SHA256SUMS'
        and j.data=='https://github.com/Ghostdehole/routing-rules/releases/download/'..tag..'/'))
    print(j.feed_tag..' '..j.client_checksums_sha256..' '..j.data_checksums_sha256)
end
local function sums(p)
    local h={}
    for line in io.lines(p) do
        local digest,name=line:match('^(%x+)  ([^%s]+)$')
        assert(hex(digest) and not h[name]); h[name]=digest
    end
    local old=arg[3]=='manifest-v2.json'
    local m,a=old and 'manifest-v2.json' or 'router-manifest.json',old and 'router-v2.tar.gz' or 'router.tar.gz'
    assert(h[m] and h[a]);print(h[m]..' '..h[a])
end
local function manifest(p,r)
    local j=loadfile_json(p)
    local allowed={['geosite.dat']=true,['geoip.dat']=true,['catalog.json']=true,['policy.json']=true,
        ['ads.srs']=true,['cn-supplement.srs']=true,['education-direct.srs']=true}
    local t=j.router; local n=0
    assert(j.schema==2 and num(j.groups,1100,4000) and core(j.canonical_tag))
    local old=p:match('/manifest%-v2%.json$')~=nil
    assert(t.asset==(old and 'router-v2.tar.gz' or 'router.tar.gz') and hex(t.sha256) and hex(t.layout_sha256))
    local assets=assert(old and j.legacy or j.passwall)
    assert(num(t.files,1100,5000) and num(t.objects,1000,t.files))
    assert(num(t.bytes,512000,12582912) and num(t.uncompressed_bytes,512000,16777216))
    for line in io.lines(r) do
        if n==0 then assert(line==j.canonical_tag,'canonical mismatch')
        else
            local h,s,f=line:match('^(%x+)%s+(%d+)%s+([^%s]+)$')
            assert(hex(h) and allowed[f] and assets[f].sha256==h and assets[f].bytes==tonumber(s),'core mismatch')
            allowed[f]=nil
        end
        n=n+1
    end
    if n==6 then
        assert(j.native and allowed['geosite.dat'] and allowed['geoip.dat'],'incomplete SRS receipt')
        allowed['geosite.dat']=nil;allowed['geoip.dat']=nil
    else assert(n==8,'incomplete release') end
    assert(not next(allowed),'incomplete release')
    if j.native then
        local m=j.native
        assert(m.router_default=='srs' and m.router_conversion==false and m.xray_download=='on-demand')
        assert(num(m.selectors,1000,5000) and hex(m.selectors_sha256))
        assert(num(m.geosite,1200,8000) and num(m.geoip,210,2000))
        for _,name in ipairs({'geosite.dat','geoip.dat'}) do
            local d=assets[name]
            assert(hex(d.sha256) and m.dat_sha256[name]==d.sha256 and num(d.bytes,1024,99999999))
        end
    end
    return t,j.canonical_tag,j.native,assets
end
local function selectors(l,m)
    if not m then assert(l.selectors==nil);return end
    local objects,count={},0
    for path,d in pairs(l.links) do if path:match('%.srs$') then objects[d]=true end end
    for name,d in pairs(l.selectors) do
        assert(#name<=140 and (name:match('^geosite%-[%w_!.@-]+$') or name:match('^geoip%-[%w_!.-]+$')))
        assert(name==name:lower() and not name:find('..',1,true) and name~='geoip-cn-without-bgp')
        assert(hex(d) and objects[d],'unbound Geo selector')
        count=count+1
    end
    assert(count==m.selectors and l.selectors['geoip-cn'] and l.selectors['geosite-cn'],'missing native selectors')
end
local function pack(p,r,raw,dir)
    local t,tag,m=manifest(p,r)
    local h=assert(io.open(raw,'rb')); local zero=string.rep('\0',512)
    local function file()
        local a=assert(h:read(512),'short tar')
        assert(a~=zero,'early tar terminator')
        assert(#a==512 and a:sub(157,157)=='0' and a:sub(346,500):match('^%z+$'),'not a plain USTAR file')
        local name=a:sub(1,100):match('^([%w./_-]+)%z+$')
        local size=tonumber(a:sub(125,136):match('^([0-7]+)%z$') or '!',8)
        assert(name and num(size,1,4194304))
        local data=assert(h:read(size));assert(#data==size)
        local pad=(512-size%512)%512
        if pad>0 then assert(h:read(pad)==zero:sub(1,pad)) end
        return name,data
    end
    local function write(f,data)
        local o=assert(io.open(dir..'/'..f,'wb')); assert(o:write(data));assert(o:close())
    end
    local name,data=file();assert(name=='layout.json' and #data<=1048576)
    local l=assert(json.parse(data));assert(l.schema==2 and l.canonical_tag==tag)
    local targets={};local n=0;local total=0
    local prefix=t.asset=='router.tar.gz' and '' or 'v2/'
    local meta={['NOTICES.txt']=true}
    for _,name in ipairs({'dns','policy','strict-policy','options','sing-box','strict'}) do
        meta[prefix..name..'.json']=true
    end
    for path,d in pairs(l.links) do
        assert(hex(d) and #path<200 and not path:find('..',1,true))
        local kind
        if path:match('^sing%-box/[%w_.-]+%.srs$') or path:match('^'..prefix..'split/[%w_.-]+%.srs$')
          or path:match('^'..prefix..'network/[%w_.-]+%.srs$') then kind='srs'
        else assert(meta[path],'unexpected layout path');meta[path]=nil;kind='data' end
        assert(not targets[d] or targets[d]==kind)
        targets[d]=kind; n=n+1
    end
    assert(n==t.files and not next(meta),'invalid layout')
    selectors(l,m)
    local sums={t.layout_sha256..'  layout.json\n'}
    write('layout.json',data)
    for _=1,t.objects do
        name,data=file()
        local key=name:match('^objects/(%x+)$')
        assert(hex(key) and targets[key],'unlisted or duplicate object')
        if targets[key]=='srs' then assert(data:sub(1,3)=='SRS') end
        targets[key]=nil;total=total+#data
        assert(total<=t.uncompressed_bytes)
        write('objects/'..key,data)
        sums[#sums+1]=key..'  objects/'..key..'\n'
    end
    assert(not next(targets) and total==t.uncompressed_bytes)
    assert(h:read(512)==zero and h:read(512)==zero,'missing terminator')
    local tail=h:read('*a');assert(#tail<10240 and not tail:find('[^%z]'),'invalid trailer')
    h:close();write('verified.sha',table.concat(sums))
end
if arg[1]=='receipt' then receipt(arg[2],arg[3],arg[4])
elseif arg[1]=='index' then checkindex(arg[2],arg[3])
elseif arg[1]=='sums' then sums(arg[2])
elseif arg[1]=='manifest' then
    local t=manifest(arg[2],arg[3]);print(t.sha256..' '..t.bytes..' '..t.layout_sha256)
elseif arg[1]=='xray' then
    local _,_,m,legacy=manifest(arg[2],arg[3])
    assert(m,'requires a native release')
    for _,name in ipairs({'geosite.dat','geoip.dat'}) do
        print(legacy[name].sha256..' '..legacy[name].bytes..' '..name)
    end
elseif arg[1]=='references' then
    local _,tag,m=manifest(arg[2],arg[3])
    local l=loadfile_json(arg[4]..'/layout.json')
    assert(tag==l.canonical_tag and m,'current feed has no native index')
    selectors(l,m)
    for key in io.lines(arg[5]) do
        assert(l.selectors[key],'unpublished active Geo selector: '..key)
    end
elseif arg[1]=='checkcache' then
    local t,tag,m=manifest(arg[2],arg[3])
    local l=loadfile_json(arg[4]..'/layout.json')
    assert(l.canonical_tag==tag and l.schema==2)
    selectors(l,m)
    local seen,n={},0
    for _,d in pairs(l.links) do
        assert(hex(d))
        if not seen[d] then seen[d]=true; n=n+1; print(d..'  objects/'..d) end
    end
    assert(n==t.objects)
elseif arg[1]=='unpack' then pack(arg[2],arg[3],arg[4],arg[5])
else error('bad operation') end
