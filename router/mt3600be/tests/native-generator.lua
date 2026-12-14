-- The upstream script runs before the adapter. Exercise the real, pinned functions
-- on a cold cache without running a proxy or writing to the package's directories.
local src=assert(io.open(arg[1],'rb')):read('*a')
local section=assert(src:match('(function check_geoview%(%).-convert%(GEO_VAR%.IP_PATH, "geoip", GEO_VAR%.IP_TAGS%)%s*end)'))
local function trial(geo)
    local calls={}
    local context={
        GEO_VAR={TO_SRS_PATH='/tmp/cold/',SITE_TAGS={google=true},IP_TAGS={telegram=true}},
        api={
            finded_com=function() return 'geoview' end, get_app_version=function() return '0.2.9' end,
            compare_versions=function() return true end, log=function() end,
            uci_get_c=function() return '/usr/share/routing-rules/current/' end,
            exec_call=function(cmd) calls[#calls+1]=cmd; return 0,'' end
        },
        fs={access=function(path)
                return geo and (path=='/usr/share/routing-rules/current/geosite.dat'
                    or path=='/usr/share/routing-rules/current/geoip.dat')
            end,mkdir=function(path) assert(path=='/tmp/cold/') end},
        next=next,pairs=pairs,string=string
    }
    local chunk=assert(loadstring(section..'\nconvert_geofile()\n'))
    setfenv(chunk,context)()
    assert(context.GEO_VAR.OK==1)
    return calls
end
assert(#trial(false)==0)
local control=trial(true)
assert(#control==2 and control[1]:find('-action convert',1,true) and control[2]:find('-action convert',1,true))
print('PASS official generator: zero GeoView conversions without DAT, two for the control')
