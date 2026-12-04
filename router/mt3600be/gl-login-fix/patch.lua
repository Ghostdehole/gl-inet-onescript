-- Modify only the known GlInjector template and the script generated from it.
-- Use the plugin's own lock and retain the current configuration as exact bytes.
local mode, folder = arg[1], arg[2]
local fs = require "nixio.fs"
local nixio = require "nixio"
local json = require "cjson"
local template = "/etc/glinjector/core.js"
local runtime = "/www/js/glinjector-local.js"
local home = "/www/gl_home.html"
local bridge = "/www/luci-static/resources/mt3600be-luci-login.html"
local tag = '(<script data%-glinjector="local" src="/js/glinjector%-local%.js%?v=)([%d%-]+)("></script>)'

local function exists(path) return fs.lstat(path) ~= nil end
local function read(path)
    assert(fs.lstat(path, "type") == "reg", "Unexpected file type: " .. path)
    local f = assert(io.open(path, "rb"))
    local data = f:read(1048577) or ""
    f:close()
    assert(#data <= 1048576, "Unexpected file size")
    return data
end
local function substitute(text, old, new)
    local at, last = text:find(old, 1, true)
    assert(at and not text:find(old, last + 1, true), "Unrecognized script template")
    return text:sub(1, at - 1) .. new .. text:sub(last + 1)
end
local oldfn = 'x=()=>location.assign(nativeLuci("/cgi-bin/luci/"))'
local newfn = 'x=' .. read(folder .. "/login.js"):gsub("%s+$","")
local oldclick = 'o.onclick=l=>{l.preventDefault();x()}'
local newclick = 'o.onclick=l=>{l.preventDefault();x(n)}'
local function transform(t, enable)
    if enable then return substitute(substitute(t,oldfn,newfn),oldclick,newclick) end
    return substitute(substitute(t,newfn,oldfn),newclick,oldclick)
end
local function config(t, live)
    local a, b = assert(t:find("GL_UI_CONFIG",1,true))
    local prefix, suffix = t:sub(1,a-1), t:sub(b+1)
    if live:sub(1,#prefix) ~= prefix or live:sub(-#suffix) ~= suffix then return nil end
    local value = live:sub(#prefix+1, #live-#suffix)
    local encoded = assert(value:match("^JSON%.parse%((.*)%)$"), "Unknown active settings format")
    assert(type(json.decode(json.decode(encoded))) == "table", "Invalid active settings")
    return value
end
local function write(path, text)
    if text == nil then assert(os.remove(path)); return end
    local tmp = path .. ".mt3600be-login-tmp"
    -- The enclosing advisory lock is also used by GlInjector's settings handler.
    local flags = nixio.open_flags("creat","excl","wronly")
    local fd = assert(nixio.open(tmp,flags,"rw-r--r--"))
    local ok, err = pcall(function()
        local pos = 0
        while pos < #text do
            local n = assert(fd:write(text,pos))
            assert(n > 0, "Short write")
            pos = pos + n
        end
        assert(fd:sync())
        local perms = exists(path) and assert(fs.stat(path).modestr, "Original permissions unavailable") or "rw-r--r--"
        assert(fs.chmod(tmp, perms), "Cannot preserve original file permissions")
    end)
    fd:close()
    if ok then ok, err = os.rename(tmp,path) end
    if not ok then os.remove(tmp); error(err) end
end
local function change()
    for _, path in ipairs({runtime,home,bridge}) do
        assert(not exists(path .. ".gz") and not exists(path .. ".br"), "Unknown compressed asset")
    end
    local original = read(template)
    local patched = original:find(newfn,1,true) ~= nil
    local stock = patched and transform(original,false) or original
    local adapted = transform(stock,true)
    local page = read(home)
    local now, usec = nixio.gettimeofday()
    local key = string.format("%d-%d", now,usec)
    local updated, count = page:gsub(tag, function(a, old, b)
        return a .. (old == key and key .. "-1" or key) .. b
    end)
    local _, mentions = page:gsub('data%-glinjector="local"', '')
    assert(count == mentions and count <= 1, "Unknown GlInjector page marker")
    local active = exists(runtime) and read(runtime) or nil
    assert(active or count == 0, "GlInjector runtime is missing")
    local live_config, live_patched
    local bridge_src = read(folder .. "/https-login.html")
    local bridge_now = exists(bridge) and read(bridge) or nil
    assert(not bridge_now or bridge_now == bridge_src, "Unrecognized HTTPS login page")
    if active then
        live_config = config(adapted,active)
        live_patched = live_config ~= nil
        if not live_config then live_config = assert(config(stock,active), "Unrecognized generated GlInjector script") end
    end
    if mode == "status" or mode == "check" then
        local ready = patched and (not active or live_patched) and bridge_now == bridge_src
        print(ready and "GlInjector native login installed" or "GlInjector native login not installed")
        return mode == "status" or ready
    end
    assert(mode == "install" or mode == "uninstall")
    local enable = mode == "install"
    local target = enable and adapted or stock
    local updates = {}
    if enable and not bridge_now then updates[#updates+1] = {bridge,nil,bridge_src} end
    if original ~= target then updates[#updates+1] = {template,original,target} end
    if active and live_patched ~= enable then
        updates[#updates+1] = {runtime,active,substitute(target,"GL_UI_CONFIG",live_config)}
        if count == 1 then updates[#updates+1] = {home,page,updated} end
    end
    if not enable and bridge_now then updates[#updates+1] = {bridge,bridge_now,nil} end
    local done = 0
    local ok, err = pcall(function()
        for i,u in ipairs(updates) do
            assert((exists(u[1]) and read(u[1]) or nil) == u[2],"Concurrent modification")
            write(u[1],u[3]); done = i
        end
    end)
    if not ok then
        for i=done,1,-1 do
            local u = updates[i]
            if (exists(u[1]) and read(u[1]) or nil) == u[3] then write(u[1],u[2]) end
        end
        error(err)
    end
    print(enable and "GlInjector native login ready" or "Original GlInjector login restored")
    return true
end
local lock
if mode == "install" or mode == "uninstall" then
    lock = assert(nixio.open("/etc/glinjector/.modify.lock","a","rw-------"))
    assert(lock:lock("tlock"),"GlInjector settings are being changed")
end
local ok, result = pcall(change)
if lock then lock:close() end
if not ok then error(result) end
if not result then os.exit(1) end
