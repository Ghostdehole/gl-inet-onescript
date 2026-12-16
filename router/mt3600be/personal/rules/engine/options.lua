local s=dofile('/usr/libexec/routing-rules/engine/settings.lua')
local j=require('luci.jsonc')
if arg[1]=='encode' then print(j.stringify(s.decode(arg[2])))
elseif arg[1]=='bits' then print(s.bits(s.load()))
elseif arg[1]=='migrate' then print(j.stringify(s.load(arg[2],true)))
elseif arg[1]=='defaults' then print(j.stringify(s.defaults))
elseif arg[1]=='get' then
    local val=s.load()[arg[2]]
    assert(type(val)=='boolean')
    print(val and '1' or '0')
else error('invalid command') end
