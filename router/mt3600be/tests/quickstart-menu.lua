-- Use the firmware's actual Lua controller loader and upstream route actions.
-- Replace only the process, installed-files, UCI and HTTP state of the fixture.
local mode, controller, dispatcher = arg[1], arg[2], arg[3]
assert(mode == "original" or mode == "patched", "expected original or patched")
assert(controller and dispatcher, "expected controller and dispatcher paths")

local alive, installed, wifi, redirected = false, true, false, nil
local uci = { set_session_id = function() end }
function uci.cursor()
    return { get = function(_, config, section, option)
        assert(config == "quickstart" and section == "main" and option == "wifi_menu")
        return wifi and "1" or "0"
    end }
end
local http = { redirect = function(url) redirected = url end }
L = {
    ctx = {}, http = http,
    dispatcher = { lang = "en", build_url = function(...) return table.concat({...}, "/") end }
}
luci = {
    http = http,
    sys = { call = function(command)
        assert(command == "pgrep quickstart >/dev/null", command)
        return alive and 0 or 1
    end }
}
nixio = { fs = { access = function(path)
    if path == "/usr/sbin/quickstart" then return installed end
    return false
end } }
package.loaded["luci.http"] = http
package.loaded["luci.model.uci"] = uci
package.loaded["luci.i18n"] = { setlanguage = function() end }
package.preload["luci.controller.quickstart"] = assert(loadfile(controller))
dofile(dispatcher)
local function build()
    return luci.dispatcher.process_lua_controller("/usr/lib/lua/luci/controller/quickstart.lua")
end

local function assert_fallback(tree)
    local route = assert(tree["admin/quickstart"])
    assert(route.action.type == "call" and route.action["function"] == "redirect_fallback")
    redirected = nil
    luci.controller.quickstart[route.action["function"]]()
    assert(redirected == "admin/status")
    assert(tree["admin/network_guide"] == nil)
end

local function assert_ready(tree)
    local home = assert(tree["admin/quickstart"])
    assert(home.action.type == "template" and home.action.path == "quickstart/home")
    assert(home.wildcard == true)
    local guide = assert(tree["admin/network_guide"]).action
    assert(guide.type == "call" and guide["function"] == "networkguide_index")
    redirected = nil
    luci.controller.quickstart[guide["function"]]()
    assert(redirected == "admin/network_guide/pages/network")
    assert(tree["admin/network_guide/pages"].wildcard)
    assert(tree["admin/nas/quickstart/auto_setup"].action.post == true)
    assert((tree["admin/quickwifi"] ~= nil) == wifi)
end

-- The real dispatcher caches the result of index() until file metadata changes.
-- Keep that already-built tree when the service starts; do not rebuild to pass.
local cold = build()
alive = true
if mode == "original" then assert_fallback(cold) else assert_ready(cold) end
assert_ready(build())
wifi = true
assert_ready(build())
installed, alive = false, false
assert_fallback(build())
print("PASS " .. mode .. ": pre-start cached tree, running daemon, optional Wi-Fi and missing daemon binary")
