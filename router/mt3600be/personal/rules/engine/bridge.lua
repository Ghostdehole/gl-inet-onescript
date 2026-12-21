-- Receive only a generated, already local PassWall2 config. Never load package Lua as code.
local home='/usr/libexec/routing-rules/engine'
local settings=dofile(home..'/settings.lua')
local runtime=dofile(home..'/runtime.lua')
local j=require('luci.jsonc')
local function read(p) return assert(j.parse(assert(settings.read(p)))) end
local function json(p,o)
    local f=assert(io.open(p,'wb'))
    assert(f:write(j.stringify(o,1)));assert(f:close())
end
local function main()
    local op,path,target,bits=arg[1],arg[2],arg[3],arg[4]
    local c=read(path)
    if not runtime.eligible('acl_default',nil,true) then print('native');return end
    if op~='preview' and os.execute(home..'/state.sh integrity')~=0 then
        io.stderr:write('MT3600BE: incompatible PassWall2, core or adapter\n')
        return os.exit(1)
    end
    local engine=runtime.slot()
    local o=bits and settings.decode(bits) or settings.load()
    if not engine then
        if op=='preview' then error('missing engine') end
        if op=='render' and c.dns and c.dns.final=='remote' then
            for _,d in ipairs(c.dns.servers) do if d.tag=='mt3600be-google-remote' then print('native');return end end
            dofile(home..'/default-cache.lua')(c.dns)
            if o.triple_dns then dofile(home..'/mt3600be_dns.lua')(c.dns) end
            json(target,c);print('legacy');return
        end
        print('native');return
    end
    if not runtime.ports(c) then
        io.stderr:write('MT3600BE: expected default ACL proxy port 2001 and local DNS port 2002\n')
        return os.exit(1)
    end
    for _,item in ipairs(c.route.rule_set or {}) do
        if item.tag:match('^rr2%.') then
            runtime.test(c,o)
            print('verified');return
        end
    end
    assert(op=='render' or op=='preview','unexpected unprocessed runtime')
    local active,local_rules=runtime.apply(c,nil,o)
    json(target,active)
    runtime.test(read(target),o,nil,local_rules)
    print('engine')
end
if not pcall(main) then
    io.stderr:write('MT3600BE: incompatible rule data, shunt selection or DNS configuration\n')
    os.exit(1)
end
