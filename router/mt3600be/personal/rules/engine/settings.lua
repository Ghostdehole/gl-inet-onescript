-- No UCI section, credentials or arbitrary path is accepted from a browser.
local j = require('luci.jsonc')
local model = {}
model.path = '/etc/mt3600be-routing/options.json'
-- Eight independent switches followed by the three encrypted DNS choices.
model.flags = { 'block_foreign_quic','reject_foreign_stun','firefox_canary','extra_ads',
                'triple_dns','startup_guard','balanced_filter','phishing_active' }
model.modes = {'encrypted_dns_cn','encrypted_dns_world','encrypted_dns_853'}
model.defaults = {
    block_foreign_quic=false, reject_foreign_stun=false, firefox_canary=true, extra_ads=false,
    triple_dns=true, startup_guard=false, balanced_filter=false, phishing_active=false,
    encrypted_dns_cn='reject', encrypted_dns_world='reject', encrypted_dns_853='reject'
}
local code={proxy='0',reject='1',direct='2'}
local value={['0']='proxy',['1']='reject',['2']='direct'}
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
    for _,k in ipairs(model.flags) do
        assert(type(o[k])=='boolean','missing flag')
        bits=bits..(o[k] and '1' or '0')
    end
    for _,k in ipairs(model.modes) do
        local digit=assert(code[o[k]],'invalid encrypted DNS policy')
        assert(k=='encrypted_dns_cn' or digit~='2','direct is restricted to domestic DNS')
        bits=bits..digit
    end
    for k in pairs(o) do assert(model.defaults[k]~=nil,'unknown setting') end
    return bits
end
function model.decode(bits)
    assert(type(bits)=='string' and #bits==#model.flags+#model.modes,'invalid settings length')
    local o={}
    for i,k in ipairs(model.flags) do
        local b=bits:sub(i,i)
        assert(b=='0' or b=='1','invalid flag')
        o[k]=b=='1'
    end
    for i,k in ipairs(model.modes) do
        local pos=#model.flags+i
        o[k]=value[bits:sub(pos,pos)]
    end
    assert(model.bits(o)==bits,'invalid settings')
    return o
end
local function parse(raw)
    assert(raw and #raw<=2048,'missing or invalid settings')
    local o=j.parse(raw)
    assert(type(o)=='table','invalid settings')
    return o
end
function model.load(path)
    local o=parse(model.read(path or model.path))
    model.bits(o)
    return o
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
