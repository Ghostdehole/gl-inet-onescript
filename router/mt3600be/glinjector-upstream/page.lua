-- Check exactly what the published GlInjector RPC would replace on this firmware.
local fs = require "nixio.fs"
local uci = require "uci"
local mode = assert(arg[1])
local home = "/www/gl_home.html"
local function read(path)
    assert(fs.lstat(path,"type") == "reg", "Expected a regular file: " .. path)
    local f = assert(io.open(path,"rb"))
    local text = f:read(1048577) or ""
    f:close()
    assert(#text <= 1048576, "Unexpected asset size")
    return text
end
local page, rom = read(home), read("/rom" .. home)
local function script_names()
    local names = {}
    for name in fs.dir("/www/js") do
        if name:match("^glinjector%-") then
            assert(fs.lstat("/www/js/" .. name,"type") == "reg", "Unexpected GlInjector asset")
            names[#names+1] = name
        end
    end
    return names
end
local function expected(core, settings)
    local value, count = core:gsub("GL_UI_CONFIG",function() return settings end)
    assert(count == 1, "Unexpected upstream template")
    -- Upstream uses the string replacement form of gsub. Some literal % values
    -- change the generated JavaScript. Reject them before migrating settings.
    assert(core:gsub("GL_UI_CONFIG",settings) == value, "Upstream cannot preserve these settings")
    return value
end
if mode == "previous" then
    local clean, count = page:gsub('<script data%-glinjector="local" src="/js/glinjector%-local%.js%?v=[%d%-]+"></script>',"")
    local names = script_names()
    assert(clean == rom and count <= 1, "The current GL home has additional customizations")
    assert(#names == count and (count == 0 or names[1] == "glinjector-local.js"), "Unknown generated assets")
    if count == 1 then
        local core = read("/etc/glinjector/core.js")
        local settings = assert(uci.cursor():get("glinjector","config","json"))
        local safe = "JSON.parse(" .. require("cjson").encode(settings) .. ")"
        local runtime = read("/www/js/glinjector-local.js")
        assert(runtime == core:gsub("GL_UI_CONFIG",function() return safe end), "Unrecognized active r9 customization")
    end
    print(count == 1 and "active" or "inactive")
elseif mode == "apply" or mode == "defaults" then
    local rpc = assert(loadfile("/usr/lib/oui-httpd/rpc/glinjector"))()
    local settings = assert(rpc.get_config().json)
    if mode == "defaults" then
        assert(settings:match("^%s*{%s*}%s*$"), "Unexpected factory appearance settings")
        settings = read(assert(arg[2])):gsub("%s+$", "")
    end
    local cfg = require("cjson").decode(settings)
    assert(type(cfg) == "table" and type(cfg.style) == "table" and type(cfg.navbar) == "table",
        "Upstream cannot activate incomplete appearance settings")
    if mode == "defaults" then
        assert(cfg.style.login.button.luci == true, "Original LuCI button missing from appearance defaults")
    end
    expected(read("/etc/glinjector/core.js"),settings)
    rpc.set_config({json=settings})
elseif mode == "current" then
    local names = script_names()
    if page == rom and #names == 0 then print("inactive"); return end
    assert(#names == 1 and names[1]:match("^glinjector%-%d+%.js$"), "Unexpected upstream runtime")
    local tag = '<script src="/js/' .. names[1] .. '"></script>'
    local expected_page, n = rom:gsub("<script.+app",function(match) return tag .. match end)
    assert(n == 1 and page == expected_page, "Unexpected generated GL home")
    local settings = assert(uci.cursor():get("glinjector","config","json"))
    assert(read("/www/js/" .. names[1]) == expected(read("/etc/glinjector/core.js"),settings),
        "Generated appearance configuration does not match UCI")
    print("active")
else
    error("Unknown page check")
end
