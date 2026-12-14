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
local function checkindex(p,tag)
    local j=loadfile_json(p)
    assert(core(tag) and j.schema==1 and j.canonical_tag==tag,'feed and canonical release differ')
    local expected='feeds-v1-'..tag:sub(7)..'-'
    assert(j.feed_tag:sub(1,#expected)==expected and #j.feed_tag==#expected+16
        and j.feed_tag:sub(-16):match('^[0-9a-f]+$'),'invalid feed name')
    assert(hex(j.client_checksums_sha256) and hex(j.data_checksums_sha256))
    assert(j.v2=='v2/manifest.json' and j.counts.client_groups>=1100)
    print(j.feed_tag..' '..j.client_checksums_sha256..' '..j.data_checksums_sha256)
end
local function sums(p)
    local h={}
    for line in io.lines(p) do
        local digest,name=line:match('^(%x+)  ([^%s]+)$')
        assert(hex(digest) and not h[name]); h[name]=digest
    end
    assert(h['manifest-v2.json'] and h['router-v2.tar.gz'])
    print(h['manifest-v2.json']..' '..h['router-v2.tar.gz'])
end
local function manifest(p,r)
    local j=loadfile_json(p)
    local allowed={['geosite.dat']=true,['geoip.dat']=true,['catalog.json']=true,['policy.json']=true,
        ['ads.srs']=true,['cn-supplement.srs']=true,['education-direct.srs']=true}
    local t=j.router; local n=0
    assert(j.schema==2 and num(j.groups,1100,4000) and core(j.canonical_tag))
    assert(t.asset=='router-v2.tar.gz' and hex(t.sha256) and hex(t.layout_sha256))
    assert(num(t.files,1100,5000) and num(t.objects,1000,t.files))
    assert(num(t.bytes,512000,12582912) and num(t.uncompressed_bytes,512000,16777216))
    for line in io.lines(r) do
        if n==0 then assert(line==j.canonical_tag,'canonical mismatch')
        else
            local h,s,f=line:match('^(%x+)%s+(%d+)%s+([^%s]+)$')
            assert(hex(h) and allowed[f] and j.legacy[f].sha256==h and j.legacy[f].bytes==tonumber(s),'legacy mismatch')
            allowed[f]=nil
        end
        n=n+1
    end
    assert(n==8 and not next(allowed),'incomplete release')
    return t,j.canonical_tag
end
local function pack(p,r,raw,dir)
    local t,tag=manifest(p,r)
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
    local meta={['NOTICES.txt']=true,['v2/dns.json']=true,['v2/policy.json']=true,
        ['v2/strict-policy.json']=true,['v2/options.json']=true,['v2/sing-box.json']=true,['v2/strict.json']=true}
    for path,d in pairs(l.links) do
        assert(hex(d) and #path<200 and not path:find('..',1,true))
        local kind
        if path:match('^sing%-box/[%w_.-]+%.srs$') or path:match('^v2/split/[%w_.-]+%.srs$')
          or path:match('^v2/network/[%w_.-]+%.srs$') then kind='srs'
        else assert(meta[path],'unexpected layout path');meta[path]=nil;kind='data' end
        assert(not targets[d] or targets[d]==kind)
        targets[d]=kind; n=n+1
    end
    assert(n==t.files and not next(meta),'invalid layout')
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
if arg[1]=='index' then checkindex(arg[2],arg[3])
elseif arg[1]=='sums' then sums(arg[2])
elseif arg[1]=='manifest' then
    local t=manifest(arg[2],arg[3]);print(t.sha256..' '..t.bytes..' '..t.layout_sha256)
elseif arg[1]=='checkcache' then
    local t,tag=manifest(arg[2],arg[3])
    local l=loadfile_json(arg[4]..'/layout.json')
    assert(l.canonical_tag==tag and l.schema==2)
    local seen,n={},0
    for _,d in pairs(l.links) do
        assert(hex(d))
        if not seen[d] then seen[d]=true; n=n+1; print(d..'  objects/'..d) end
    end
    assert(n==t.objects)
elseif arg[1]=='unpack' then pack(arg[2],arg[3],arg[4],arg[5])
else error('bad operation') end
