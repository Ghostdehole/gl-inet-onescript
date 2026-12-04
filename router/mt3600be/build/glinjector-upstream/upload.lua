-- GPL-3.0-only. Uploaded files are handed to nginx through individual write-only slots.
local nixio = require "nixio"
local fs = require "nixio.fs"
local slots = {bg_login = true, bg_home = true}
local formats = {jpg = true, png = true, apng = true, gif = true}
local limit = 5 * 1024 * 1024
local dir = "/var/run"

local function safe_dir(path)
    local st = assert(fs.stat(path))
    assert(st.type == "dir" and st.uid == 0 and st.modestr:sub(5,5) ~= "w" and
        st.modestr:sub(8,8) ~= "w", "Unsafe upload directory")
end

local function locked(fn)
    local lock = assert(nixio.open("/etc/glinjector/.upload.lock", "a", "rw-------"))
    if not lock:lock("tlock") then lock:close(); error("An upload is in progress") end
    local ok, result = pcall(fn)
    lock:close()
    if not ok then error(result) end
    return result
end

local function check_slot(p)
    assert(type(p) == "table" and type(p.prefix) == "string" and slots[p.prefix], "Unknown wallpaper slot")
    return p.prefix
end

local function source(prefix, id)
    return dir .. "/glinjector_" .. prefix .. "_" .. id .. ".upload"
end

local function valid_id(id)
    return type(id) == "string" and #id == 32 and id:match("^[0-9a-f]+$") ~= nil
end

local function prepare(p)
    local prefix = check_slot(p)
    return locked(function()
        safe_dir(dir)
        local now, count = os.time(), 0
        for name in fs.dir(dir) do
            local slot, id = name:match("^glinjector_(bg_[a-z]+)_([0-9a-f]+)%.upload$")
            if not slot then slot, id = name:match("^%.glinjector_(bg_[a-z]+)_([0-9a-f]+)%.claim$") end
            if slots[slot] and valid_id(id) then
                local path = dir .. "/" .. name
                local st = fs.lstat(path)
                if st and st.type == "reg" and st.uid == 0 and st.nlink == 1 then
                    if now - st.mtime > 600 then assert(os.remove(path)) else count = count + 1 end
                end
            end
        end
        assert(count < 8, "Too many pending wallpaper uploads")
        local random = assert(io.open("/dev/urandom", "rb"))
        local nonce = random:read(16)
        random:close()
        assert(nonce and #nonce == 16, "No random upload ID")
        local id = nonce:gsub(".", function(c) return string.format("%02x", c:byte()) end)
        local path = source(prefix, id)
        local fd = assert(nixio.open(path, nixio.open_flags("creat","excl","wronly"), "rw-------"))
        local ok = fs.chown(path, 0, "nogroup") and fs.chmod(path, "rw--w----")
        fd:close()
        if not ok then os.remove(path); error("Cannot prepare upload for the GL web server") end
        return {path = path, id = id}
    end)
end

local function u32(s, i)
    local a,b,c,d = s:byte(i,i+3)
    if not d then return nil end
    return ((a*256 + b)*256 + c)*256 + d
end

local function image_matches(s, ext)
    if ext == "jpg" then return s:sub(1,3) == "\255\216\255" and s:sub(-2) == "\255\217" end
    if ext == "gif" then
        return #s >= 14 and (s:sub(1,6) == "GIF87a" or s:sub(1,6) == "GIF89a") and s:sub(-1) == ";"
    end
    if s:sub(1,8) ~= "\137PNG\r\n\26\n" or u32(s,9) ~= 13 or s:sub(13,16) ~= "IHDR" then return false end
    local pos, animated, image = 9, false, false
    while pos + 11 <= #s do
        local length, kind = u32(s,pos), s:sub(pos+4,pos+7)
        local following = pos + length + 12
        if following > #s + 1 then return false end
        if kind == "acTL" and length == 8 and not image then animated = true end
        if kind == "IDAT" then image = true end
        if kind == "IEND" then
            return image and length == 0 and following == #s+1 and (ext == "png" or animated)
        end
        pos = following
    end
    return false
end

local function same_file(a,b)
    return a and b and a.type == "reg" and b.type == "reg" and a.uid == 0 and b.uid == 0
        and a.nlink == 1 and b.nlink == 1 and a.ino ~= nil and a.dev ~= nil
        and a.ino == b.ino and a.dev == b.dev
end

local function read_claim(path, original, ext)
    local fd = assert(nixio.open(path, nixio.open_flags("rdonly","nonblock")))
    local ok, bytes = pcall(function()
        local before = fd:stat()
        assert(same_file(original,before) and before.size > 0 and before.size <= limit, "Invalid upload file")
        local chunks, total = {}, 0
        repeat
            local chunk = assert(fd:read(8192), "Cannot read uploaded image")
            total = total + #chunk
            assert(total <= before.size, "Uploaded image changed")
            chunks[#chunks+1] = chunk
        until #chunk == 0
        local after = fd:stat()
        assert(same_file(before,after) and same_file(after,fs.lstat(path)) and total == before.size
            and after.size == total and before.mtime == after.mtime and before.ctime == after.ctime,
            "Uploaded image changed")
        local data = table.concat(chunks)
        assert(image_matches(data,ext), "Wallpaper type does not match its file contents")
        return data
    end)
    fd:close()
    if not ok then error(bytes) end
    return bytes
end

local function store(path, id, data)
    local pending = "/www/upload/.glinjector-" .. id .. ".tmp"
    local fd = assert(nixio.open(pending, nixio.open_flags("creat","excl","wronly"), "rw-r--r--"))
    local ok, reason = pcall(function()
        local offset = 0
        while offset < #data do
            local n = assert(fd:write(data, offset))
            assert(n > 0, "Short wallpaper write")
            offset = offset + n
        end
        assert(fd:sync())
    end)
    fd:close()
    if ok then ok, reason = os.rename(pending, path) end
    if not ok then os.remove(pending); error(reason) end
end

local function publish(p)
    local prefix = check_slot(p)
    assert(valid_id(p.id) and type(p.ext) == "string" and #p.ext <= 4, "Invalid upload reference")
    local ext = p.ext:lower()
    assert(formats[ext], "Unsupported wallpaper format")
    return locked(function()
        safe_dir(dir)
        safe_dir("/www/upload")
        local path = source(prefix, p.id)
        local original = fs.lstat(path)
        assert(same_file(original,original), "Missing or invalid upload slot")
        local claim = dir .. "/.glinjector_" .. prefix .. "_" .. p.id .. ".claim"
        assert(not fs.lstat(claim) and os.rename(path,claim), "Cannot claim uploaded file")
        local ok, result = pcall(function()
            assert(fs.chmod(claim, "rw-------"))
            local data = read_claim(claim,original,ext)
            local url = "/upload/glinjector-" .. prefix .. "." .. ext
            local target = fs.lstat("/www" .. url)
            assert(not target or same_file(target,target), "Unexpected existing wallpaper")
            store("/www" .. url, p.id, data)
            return {path = url .. "?v=" .. p.id}
        end)
        assert(os.remove(claim))
        if not ok then error(result) end
        return result
    end)
end

return {prepare=prepare, publish=publish}
