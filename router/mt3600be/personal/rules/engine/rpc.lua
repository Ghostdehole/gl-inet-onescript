#!/usr/bin/lua
-- rpcd executable plugin. The ACL grants just these two methods to LuCI.
local home='/usr/libexec/routing-rules/engine'
local dir='/tmp/mt3600be-routing'
local base='/usr/share/routing-rules'
local j=require('luci.jsonc')
local s=dofile(home..'/settings.lua')
local function recovery_pending()
    -- A dangling journal link must not look like a fresh installation.
    return os.execute('test ! -e '..base..'/.pending && test ! -L '..base..'/.pending')~=0
end
local function report()
    local p=assert(io.popen(home..'/state.sh info'))
    local rev,quiet,guard,paused,cron,tcp,version,integrity,apply=p:read('*l','*l','*l','*l','*l','*l','*l','*l','*l')
    p:close()
    local u=require('uci').cursor()
    local function section(kind)
        local row
        u:foreach('passwall2',kind,function(e)row=row or e end)
        return row or {}
    end
    local cfg=section('global')
    local n=cfg.node and u:get_all('passwall2',cfg.node) or {}
    local f=section('global_forwarding')
    local o=s.load()
    local r={version='1.6.15',revision=rev,options=o,defaults=s.defaults,mode=f.tcp_proxy_way=='tproxy' and 'tproxy' or 'redirect',
        core=(version or ''):match('^[%d%.]+$') or '-',guard=guard=='guarded',pending=quiet~='clean',
        recoveryPending=recovery_pending(),paused=paused=='paused',scheduled=cron=='scheduled' or cron=='daily',
        daily=cron=='daily',active=false,tcp=tcp,
        installed=s.tag(base..'/current/release'),previous=s.tag(base..'/previous/release'),
        has_bundle=s.read(base..'/current/active-slot')~=nil,ipv6=f.ipv6_tproxy=='1',
        selected=cfg.enabled=='1' and n.type=='sing-box' and n.protocol=='_shunt' and n.shunt_group=='CN',
        intact=integrity=='intact',attached=integrity=='intact' and section('global_app').sing_box_file==home..'/launch.sh'}
    r.entryProtected=r.attached and os.execute(home..'/entry-guard.sh status >/dev/null 2>&1')==0
    r.corePending=os.execute('for m in /usr/bin/.mt3600be-sing-box /tmp/mt3600be-core-hold;do test ! -e "$m" && test ! -L "$m" || exit 1;done')~=0
    r.applyPending=apply=='pending'
    r.recoveryPending=r.recoveryPending or r.corePending or r.applyPending
    if not r.recoveryPending and r.attached and r.selected and f.ipv6_tproxy=='0'
        and cfg.client_proxy=='1' and cfg.localhost_proxy=='0' and f.tcp_proxy_way==r.mode
        and r.tcp==r.mode and r.has_bundle and r.guard==o.startup_guard then
        local ok,a,b,c,d,filters,expires,native,phish=pcall(function()
            local conf=assert(j.parse(s.read('/tmp/etc/passwall2/acl/acl_default.json')))
            local count,status,until_utc,binary,p=dofile(home..'/runtime.lua').test(conf,nil,true)
            return count,#conf.route.rule_set,#conf.route.rules,#conf.dns.rules,status,until_utc,binary,p
        end)
        if ok then
            r.active=true;r.assets=a;r.total=b;r.routes=c;r.dns=d
            r.filters=filters;r.expires=expires;r.native=native
            r.phishing=phish.status;r.phish_count=phish.count;r.phish_expires=phish.expires
        end
    end
    local raw=s.read(dir..'/job') or ''
    local id,op,code,ts,target=raw:match('^(%x+) (%a+) (%a+) (%d+) ([%w%-]+)')
    if id then
        if code=='running' and os.execute('flock -n '..dir..'/submit.lock true >/dev/null 2>&1')==0 then
            -- A closed worker must not leave a permanent "in progress" screen.
            if raw==s.read(dir..'/job') then code='interrupted' end
        end
        r.job={id=id,op=op,code=code,stamp=tonumber(ts),target=target}
    end
    local ts2,result=(s.read(dir..'/scheduled') or ''):match('^(%d+) (%a+)')
    if ts2 then r.lastCheck={stamp=tonumber(ts2),code=result} end
    return r
end
local function submit()
    local input=io.read('*l') or ''
    assert(#input<=450)
    local req=assert(j.parse(input))
    local op=req.operation
    assert(({apply=true,check=true,update=true,install=true,rollback=true,resume=true})[op])
    assert(type(req.revision)=='string' and #req.revision==24 and req.revision:match('^[a-f0-9]+$'))
    local bits=s.bits(s.decode(req.bits))
    local mode=s.mode(req.mode)
    local state=report()
    if state.recoveryPending then return {error='recovery'} end
    if state.revision~=req.revision then return {error='stale'} end
    if state.pending then return {error='pending'} end
    if not state.attached or not state.selected then return {error='profile'} end
    if op=='apply' and not state.active then return {error='inactive'} end
    if op=='rollback' and not state.previous then return {error='no_previous'} end
    if op=='update' and state.paused then return {error='paused'} end
    -- Only fixed enums, a fixed-length digest and validated numeric settings reach jobs.sh.
    local p=assert(io.popen(table.concat({home..'/jobs.sh','queue',op,req.revision,bits,mode},' ')))
    local reply=p:read('*l') or ''; p:close()
    if #reply==16 and reply:match('^[a-f0-9]+$') then return {id=reply} end
    if reply=='stale' or reply=='pending' or reply=='busy' or reply=='recovery' then return {error=reply} end
    return {error='failed'}
end
if arg[1]=='list' then
    print('{"status":{},"submit":{"operation":"", "revision":"", "bits":"", "mode":""}}')
elseif arg[1]=='call' then
    local f=({status=report,submit=submit})[arg[2]]
    if not f then os.exit(1) end
    local ok,data=pcall(f)
    print(j.stringify(ok and data or {error='invalid'}))
else os.exit(1) end
