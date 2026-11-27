-- Lua 5.1 regression tests with a memory-backed file system, UCI and clock.
local fs, nixio, files, inode, tick = {}, {}, {}, 0, 0
local mode = "rw-r--r--"
local function put(path, bytes)
    inode = inode + 1
    local f = {data = bytes, ino = inode, dev = 1, type = "reg", uid = 0, modestr = mode, mtime = 100}
    files[path] = f
    return f
end
fs.stat = function(path)
    local f = files[path]
    if f then f.size = #f.data end
    return f
end
fs.lstat = fs.stat
fs.chown = function(p, uid, group) assert(group == "nogroup"); files[p].uid = uid; return true end
fs.chmod = function(p, m) files[p].modestr = m; return true end
fs.dir = function(p)
    local names = {}
    for path in pairs(files) do
        if path:sub(1, #p+1) == p .. "/" then names[#names+1] = path:sub(#p+2) end
    end
    local i = 0
    return function() i = i + 1; return names[i] end
end
nixio.gettimeofday = function() tick = tick + 1; return 110, tick end
nixio.open_flags = function(...) return table.concat({...}, ",") end
nixio.open = function(path, flags, permissions)
    if flags:find("excl", 1, true) and files[path] then return nil end
    if not files[path] and (flags == "a" or flags:find("creat", 1, true)) then
        put(path, "").modestr = permissions
    end
    local file = files[path]
    if not file then return nil end
    local pos = 0
    return {
        stat = function() return fs.stat(path) end,
        lock = function(_, which) return which == "tlock" end,
        read = function(_, n)
            local part = file.data:sub(pos+1, pos+n)
            pos = pos + #part
            return part
        end,
        write = function(_, data, offset)
            local part = data:sub(offset+1, offset+5)
            file.data = file.data .. part
            return #part
        end,
        close = function() return true end, sync = function() return true end,
    }
end
package.preload.nixio = function() return nixio end
package.preload["nixio.fs"] = function() return fs end
local saved, fail_commit
package.preload.uci = function()
    return {cursor = function()
        local pending
        return {
            get = function() return saved end,
            set = function(_, section, key, field, value)
                assert(section == "glinjector" and key == "config" and field == "json")
                pending = value; return true
            end,
            commit = function() if fail_commit then return nil end; saved = pending; return true end,
        }
    end}
end
package.preload.cjson = function()
    return {decode = function()
        return {style = {login = {}, system = {}}, misc = {}, navbar = {buttons = {}}}
    end, encode = function(s) return string.format("%q", s) end}
end
local rpc = dofile(assert(arg[1], "Path to rpc.lua required"))
io.open = function(p)
    local f = files[p]
    if not f then return nil end
    return {read = function(_, n) return f.data:sub(1,n) end, close = function() end}
end
os.rename = function(a,b) files[b] = assert(files[a]); files[a] = nil; return true end
os.remove = function(p) files[p] = nil; return true end
local dir = put("/var/run", ""); dir.type = "dir"; dir.modestr = "rwxr-xr-x"
local home = "/www/gl_home.html"
local js = "/www/js/glinjector-local.js"
put(home, '<body><aside>existing</aside><script src="/js/app.123.js"></script></body>')
put("/etc/glinjector/core.js", "let value = GL_UI_CONFIG")
assert(rpc.get_config().json == "{}")
rpc.set_config({json = "{}"})
rpc.set_config({json = '{"revision":2}'})
assert(rpc.get_config().json == '{"revision":2}')
local before, previous = files[home].data, files[js].data
assert(before:find("<aside>existing</aside>",1,true))
local _, markers = before:gsub('data%-glinjector="local"', ""); assert(markers == 1)
assert(previous:find("JSON.parse(",1,true))
fail_commit = true
assert(not pcall(rpc.set_config,{json = '{"revision":3}'}))
assert(files[home].data == before and files[js].data == previous and saved == '{"revision":2}')
local first = rpc.prepare_upload({prefix = "bg_login"})
local second = rpc.prepare_upload({prefix = "bg_home"})
assert(first.path ~= second.path and files[first.path].modestr == "rw--w----")
files[first.path].data = "\137PNG\r\n\26\nfixture"
local image = rpc.upload_image({prefix = "bg_login", id = first.id})
assert(image.path:match("^/upload/glinjector%-bg_login%.png%?v=%d+$") and not files[first.path])
assert(files["/www/upload/glinjector-bg_login.png"].data == "\137PNG\r\n\26\nfixture")
assert(not pcall(rpc.upload_image,{prefix="bg_home", id=second.id}))
assert(not pcall(rpc.prepare_upload,{prefix="unknown"}))
assert(not pcall(rpc.upload_image,{prefix="bg_login", id="unknown"}))
dir.modestr = "rwxrwxrwx"
assert(not pcall(rpc.prepare_upload,{prefix="bg_home"}))
print("PASS: settings, rollback, isolated image slots, image types and runtime permissions")
