-- GPL-3.0. Router-side adapter for the GL SDK 4 customization page.
local uci = require "uci"
local json = require "cjson"
local nixio = require "nixio"
local fs = require "nixio.fs"
local home = "/www/gl_home.html"
local script = "/www/js/glinjector-local.js"
local tag_pattern = '<script data%-glinjector="local" src="/js/glinjector%-local%.js%?v=[%d%-]+"></script>'
local slots = {bg_login = true, bg_home = true}

local function slot(params)
    assert(type(params) == "table" and slots[params.prefix], "Unknown background slot")
    return params.prefix
end

local function upload_path(prefix, id)
    assert(type(id) == "string" and #id <= 32 and id:match("^%d+_%d+$"), "Invalid upload ID")
    return "/var/run/glinjector_" .. prefix .. "_" .. id .. ".upload"
end

local function read_file(path, limit)
    local file = assert(io.open(path, "rb"))
    local data = file:read(limit + 1) or ""
    file:close()
    assert(#data <= limit, "File too large")
    return data
end

-- Called under the plugin lock, only in root-controlled destination folders.
local function replace(path, data)
    local tmp = path .. ".glinjector-new"
    local flags = nixio.open_flags("creat", "excl", "wronly")
    os.remove(tmp)
    local fd = assert(nixio.open(tmp, flags, "rw-r--r--"))
    local ok, reason = pcall(function()
        local offset = 0
        while offset < #data do
            local count = assert(fd:write(data, offset))
            assert(count > 0, "Short write")
            offset = offset + count
        end
        assert(fd:sync())
    end)
    fd:close()
    if ok then ok, reason = os.rename(tmp, path) end
    if not ok then os.remove(tmp); error(reason) end
end

local function locked(fn)
    local file = assert(nixio.open("/etc/glinjector/.modify.lock", "a", "rw-------"))
    if not file:lock("tlock") then file:close(); error("Another change is in progress") end
    local ok, result = pcall(fn)
    file:close()
    if not ok then error(result) end
    return result
end

local function validate(value, depth)
    assert(depth < 12, "Configuration is too deeply nested")
    if type(value) ~= "table" then return end
    for key, child in pairs(value) do
        assert(key ~= "__proto__" and key ~= "prototype" and key ~= "constructor", "Invalid key")
        if type(child) == "string" then
            assert(#child <= 4096 and not child:find("[%c<>]"), "Invalid text")
            if key == "icon" then
                assert(child:match("^[%w _%-]*$"), "Invalid icon class")
            elseif key == "url" or key == "link" then
                assert(not child:find("[\\%s\"'();{}]"), "Invalid URL")
                assert(child == "" or child:match("^https?://[^/]") or child:match("^/[^/]") or
                    child == "/" or child:match("^#/"), "Unsupported URL scheme")
            else
                assert(not child:find("[\\{};]"), "Invalid style or text")
            end
        end
        validate(child, depth + 1)
    end
end

local function save(params)
    assert(type(params) == "table" and type(params.json) == "string" and #params.json <= 32768)
    local cfg = json.decode(params.json)
    assert(type(cfg) == "table" and type(cfg.style) == "table" and type(cfg.style.login) == "table"
        and type(cfg.style.system) == "table" and type(cfg.misc) == "table"
        and type(cfg.navbar) == "table" and type(cfg.navbar.buttons) == "table", "Invalid configuration")
    validate(cfg, 0)
    local core = read_file("/etc/glinjector/core.js", 262144)
    -- A JSON string literal passed to JSON.parse cannot become executable JS.
    local content, substitutions = core:gsub("GL_UI_CONFIG", function()
        return "JSON.parse(" .. json.encode(params.json) .. ")"
    end)
    assert(substitutions == 1, "Unknown plugin template")
    return locked(function()
        local before = read_file(home, 1048576)
        local clean = before:gsub(tag_pattern, "")
        local pos = assert(clean:find('<script[^>]+src="/js/app[%.%-]'), "Unsupported GL home page")
        local sec, usec = nixio.gettimeofday()
        local tag = string.format('<script data-glinjector="local" src="/js/glinjector-local.js?v=%d-%d"></script>', sec, usec)
        local after = clean:sub(1, pos - 1) .. tag .. clean:sub(pos)
        local previous = fs.stat(script) and read_file(script, 524288)
        local cursor = uci.cursor()
        replace(script, content)
        local published, errmsg = pcall(function()
            if after ~= before then replace(home, after) end
            assert(cursor:set("glinjector", "config", "json", params.json))
            assert(cursor:commit("glinjector"))
        end)
        if not published then
            if after ~= before then replace(home, before) end
            if previous then replace(script, previous) else os.remove(script) end
            error(errmsg)
        end
        return {}
    end)
end

local function prepare_upload(params)
    local prefix = slot(params)
    return locked(function()
        local dir = assert(fs.stat("/var/run"))
        assert(dir.type == "dir" and dir.uid == 0 and dir.modestr:sub(5, 5) ~= "w"
            and dir.modestr:sub(8, 8) ~= "w", "Unsafe runtime directory")
        local sec, usec = nixio.gettimeofday()
        local pending = 0
        for name in fs.dir("/var/run") do
            if name:match("^glinjector_bg_login_%d+_%d+%.upload$") or
                    name:match("^glinjector_bg_home_%d+_%d+%.upload$") then
                local path = "/var/run/" .. name
                local st = fs.lstat(path)
                if st and st.uid == 0 and st.type == "reg" then
                    if sec - st.mtime > 600 then os.remove(path) else pending = pending + 1 end
                end
            end
        end
        assert(pending < 8, "Too many pending uploads")
        local id = string.format("%d_%d", sec, usec)
        local path = upload_path(prefix, id)
        local fd = assert(nixio.open(path, nixio.open_flags("creat", "excl", "wronly"), "rw-------"))
        fd:close()
        -- On beta2 Nginx writes uploads as nobody:nogroup. Other users cannot
        -- replace files in /var/run. The RPC stays the owner and checks the fd.
        if not fs.chown(path, 0, "nogroup") or not fs.chmod(path, "rw--w----") then
            os.remove(path); error("Cannot prepare upload")
        end
        return {path = path, id = id}
    end)
end

local function upload(params)
    local prefix = slot(params)
    local source = upload_path(prefix, params.id)
    return locked(function()
        -- O_NONBLOCK avoids waiting on a FIFO, and fd/path identity rejects symlinks.
        local expected = assert(fs.lstat(source))
        assert(expected.type == "reg" and expected.uid == 0 and expected.size <= 5 * 1024 * 1024)
        local fd = assert(nixio.open(source, nixio.open_flags("rdonly", "nonblock")))
        local actual = fd:stat()
        if not actual or actual.ino ~= expected.ino or actual.dev ~= expected.dev or actual.type ~= "reg" then
            fd:close(); error("Upload changed")
        end
        local chunks, total = {}, 0
        while true do
            local block = fd:read(8192)
            if not block then fd:close(); error("Upload read failed") end
            if #block == 0 then break end
            total = total + #block
            if total > 5 * 1024 * 1024 then fd:close(); error("Image too large") end
            chunks[#chunks + 1] = block
        end
        fd:close()
        local data = table.concat(chunks)
        local ext
        if data:sub(1, 8) == "\137PNG\r\n\26\n" then ext = "png"
        elseif data:sub(1, 3) == "\255\216\255" then ext = "jpg"
        elseif data:sub(1, 6) == "GIF87a" or data:sub(1, 6) == "GIF89a" then ext = "gif" end
        assert(ext, "Expected JPEG, PNG, APNG or GIF data")
        local path = "/upload/glinjector-" .. prefix .. "." .. ext
        replace("/www" .. path, data)
        os.remove(source)
        return {path = path .. "?v=" .. os.time()}
    end)
end

return {
    get_config = function() return {json = uci.cursor():get("glinjector", "config", "json") or "{}"} end,
    set_config = save,
    prepare_upload = prepare_upload,
    upload_image = upload
}
