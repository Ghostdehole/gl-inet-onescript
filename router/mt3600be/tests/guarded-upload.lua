-- Exercise wallpaper RPC decisions with normal images and isolated filesystem metadata.
local implementation, jpg_path = assert(arg[1]), assert(arg[2])
local sample = assert(io.open(jpg_path, "rb"))
local jpeg = sample:read("*a"); sample:close()
local function unhex(s) return (s:gsub("..", function(pair) return string.char(tonumber(pair,16)) end)) end
local png = unhex("89504e470d0a1a0a0000000d4948445200000001000000010802000000907753de0000000c49444154789c63a8d6750600021200ec6a379fdd0000000049454e44ae426082")
local gif = unhex("474946383761010001008100007b2d430000000000000000002c000000000100010000080400010404003b")
local apng = unhex("89504e470d0a1a0a0000000d4948445200000001000000010802000000907753de000000086163544c0000000200000000f38d93700000001a6663544c00000000000000010000000100000000000000000001000a00005a7f30d00000000c49444154789c63a8d6750600021200ec6a379fdd0000001a6663544c00000001000000010000000100000000000000000001000a0000c10cda04000000106664415400000002789c636060f80f000103010068bfedf40000000049454e44ae426082")
local files, next_inode, seq = {}, 0, 0
local function add(path, mode, kind)
    next_inode = next_inode + 1
    local f = {type=kind or "reg", uid=0, nlink=1, ino=next_inode, dev=8, modestr=mode,
        data="", mtime=os.time(), ctime=os.time()}
    files[path] = f
    return f
end
add("/var/run","rwxr-xr-x","dir")
add("/www/upload","rwxr-xr-x","dir")
local function stat(f)
    if not f then return nil end
    local st = {}
    for k, v in pairs(f) do if k ~= "data" then st[k] = v end end
    st.size = #f.data
    return st
end
local fs = {}
function fs.stat(path) return stat(files[path]) end
fs.lstat = fs.stat
function fs.dir(dir)
    local iterator = pairs(files)
    local path
    return function()
        repeat path = iterator(files,path)
        until not path or path:sub(1,#dir+1) == dir.."/"
        return path and path:sub(#dir+2)
    end
end
function fs.chown(path, uid, group) assert(group == "nogroup"); files[path].uid=uid; return true end
function fs.chmod(path,mode) files[path].modestr=mode; return true end
local nixio = {open_flags=function(...) return table.concat({...},",") end}
function nixio.open(path,flags,mode)
    local f=files[path]
    if f and flags:find("excl",1,true) then return nil end
    if not f and (flags=="a" or flags:find("creat",1,true)) then f=add(path,mode) end
    if not f then return nil end
    local pos=0
    return {
        close=function() return true end, sync=function() return true end,
        lock=function(_,operation) return operation=="tlock" end, stat=function() return stat(f) end,
        read=function(_,n)
            local data=f.data:sub(pos+1,pos+n); pos=pos+#data; return data
        end,
        write=function(_,data,offset)
            local part=data:sub(offset+1,offset+1024); f.data=f.data..part; return #part
        end
    }
end
package.preload.nixio=function() return nixio end
package.preload["nixio.fs"]=function() return fs end
local guard=dofile(implementation)
io.open=function(p,mode)
    assert(p=="/dev/urandom" and mode=="rb");seq=seq+1
    return {read=function(_,len) return string.rep(string.char(seq),len) end,close=function() end}
end
os.rename=function(a,b) files[b]=assert(files[a]); files[a]=nil; return true end
os.remove=function(p) assert(files[p]);files[p]=nil;return true end
os.execute=function() error("unexpected shell invocation") end

local function slot(prefix,bytes)
    local s=guard.prepare{prefix=prefix}
    assert(#s.id==32 and s.id:match("^[0-9a-f]+$"))
    assert(files[s.path].modestr=="rw--w----"); files[s.path].data=bytes;return s
end
local old=add("/www/upload/bg_home_1234.jpg","rw-r--r--");old.data=jpeg
local a,b=slot("bg_login",png),slot("bg_home",gif)
assert(a.id~=b.id)
for _,row in ipairs({{"bg_login",a,"png",png},{"bg_home",b,"gif",gif},
        {"bg_login",slot("bg_login",apng),"apng",apng},{"bg_home",slot("bg_home",jpeg),"JPG",jpeg}}) do
    local prefix,s,ext,data=unpack(row)
    local result=guard.publish{prefix=prefix,id=s.id,ext=ext}
    local path="/upload/glinjector-"..prefix.."."..ext:lower()
    assert(result.path==path.."?v="..s.id and files["/www"..path].data==data)
    assert(not files[s.path] and not pcall(guard.publish,{prefix=prefix,id=s.id,ext=ext}))
end
assert(files["/www/upload/bg_home_1234.jpg"].data==jpeg)
assert(files["/www/upload/glinjector-bg_home.gif"].data==gif)
assert(not pcall(guard.prepare,{prefix="other"}))
local function reject(bytes,ext,adjust)
    local s=slot("bg_login",bytes)
    if adjust then adjust(files[s.path]) end
    assert(not pcall(guard.publish,{prefix="bg_login",id=s.id,ext=ext}))
    assert(files["/www/upload/glinjector-bg_login.png"].data==png)
    if files[s.path] then files[s.path]=nil end
end
reject(gif,"png")
reject(png,"apng")
reject(png,"unknown")
reject(png,"png",function(f) f.type="lnk" end)
reject(png,"png",function(f) f.uid=1000 end)
reject(png,"png",function(f) f.nlink=2 end)
reject(string.rep("x",5*1024*1024+1),"png")
for i=1,8 do slot("bg_home","") end
assert(not pcall(guard.prepare,{prefix="bg_home"}))
print("PASS: four supported image formats, independent slots, one-use IDs, ownership and inode checks, size and count limits, prior wallpapers.")
