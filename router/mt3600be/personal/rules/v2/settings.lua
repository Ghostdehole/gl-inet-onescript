-- No UCI section, credentials or arbitrary path is accepted from a browser.
local j = require('luci.jsonc')
local model = {}
model.path = '/etc/mt3600be-routing/options.json'
model.keys = { 'block_foreign_quic', 'reject_foreign_stun', 'block_encrypted_dns',
               'firefox_canary', 'extra_ads', 'triple_dns', 'startup_guard', 'balanced_filter', 'phishing_active' }
model.defaults = {
    block_foreign_quic=false, reject_foreign_stun=false, block_encrypted_dns=true,
    firefox_canary=true, extra_ads=false, triple_dns=true, startup_guard=false, balanced_filter=false,
    phishing_active=false
}
function model.read(path)
    local f = io.open(path,'rb')
    if not f then return nil end
    local s = f:read('*a')
    f:close()
    return s
end
function model.bits(o)
    assert(type(o)=='table')
    local bits=''
    for _,k in ipairs(model.keys) do
        assert(type(o[k])=='boolean','missing flag')
        bits=bits..(o[k] and '1' or '0')
    end
    for k in pairs(o) do assert(model.defaults[k]~=nil,'unknown flag') end
    return bits
end
function model.decode(bits)
    assert(type(bits)=='string' and #bits==#model.keys and bits:match('^[01]+$'),'invalid settings')
    local o={}
    for i,k in ipairs(model.keys) do o[k]=bits:sub(i,i)=='1' end
    return o
end
function model.load(path, migrate)
    local raw=assert(model.read(path or model.path),'missing settings')
    assert(#raw<=2048,'invalid length')
    local o=assert(j.parse(raw))
    -- Old settings files never opt into new filters. Stale browser requests
    -- must still pass the full-width decode() check.
    if o.balanced_filter==nil then o.balanced_filter=false end
    if o.phishing_active==nil then o.phishing_active=false end
    if migrate then
        for _,k in ipairs({'triple_dns','startup_guard'}) do
            if o[k]==nil then o[k]=model.defaults[k] end
        end
    end
    return model.decode(model.bits(o))
end
function model.mode(v)
    assert(v=='redirect' or v=='tproxy','invalid mode')
    return v
end
function model.tag(file)
    local s=(model.read(file) or ''):match('^([^\n]+)') or ''
    if #s==31 and s:match('^rules%-%d%d%d%d%d%d%d%d%d%d%d%d%-%x+$') then return s end
end
return model
