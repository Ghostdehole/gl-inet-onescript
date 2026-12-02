-- Preserve first-match order. Combine only adjacent rules that differ in one
-- positive OR-list and have identical DNS actions and matching options.
local matcher = {domain=true,domain_suffix=true,domain_keyword=true,domain_regex=true,rule_set=true}
local option = {action=true,server=true,disable_cache=true,rewrite_ttl=true,client_subnet=true,invert=true}

local function matchfield(rule)
    if rule.action ~= "route" or not rule.server or rule.invert then return end
    local field
    for k,v in pairs(rule) do
        if matcher[k] then
            if field or type(v) ~= "table" or #v == 0 then return end
            field = k
        elseif not option[k] or type(v) == "table" then return end
    end
    return field
end

local function pair(block, route, field)
    if not field or block.action ~= "predefined" or block.rcode ~= "NOERROR" then return end
    local q = block.query_type
    if type(q) ~= "table" or #q ~= 1 or (q[1] ~= "A" and q[1] ~= "AAAA") then return end
    for k in pairs(block) do
        if k~=field and k~="action" and k~="query_type" and k~="rcode" and k~="invert" then return end
    end
    if block.invert or type(block[field]) ~= "table" or #block[field] ~= #route[field] then return end
    for n,v in ipairs(block[field]) do if v ~= route[field][n] then return end end
    return q[1]
end

local function compatible(a,b,field)
    if not a or a.field~=field or not field or a.family~=b.family then return false end
    for k in pairs(option) do if a.route[k] ~= b.route[k] then return false end end
    return true
end

return function(rules)
    local out, prev, i = {}, nil, 1
    while i<=#rules do
        local route, block, family = rules[i]
        if rules[i+1] then family=pair(route,rules[i+1],matchfield(rules[i+1])) end
        if family then block,route=route,rules[i+1];i=i+1 end
        local field = matchfield(route)
        local cur = {field=field,route=route,block=block,family=family}
        if compatible(prev,cur,field) then
            -- Allocate a fresh list once so no other generated rule is changed.
            if not prev.seen then
                local list,seen={},{}
                for _,v in ipairs(prev.route[field]) do
                    if not seen[v] then list[#list+1]=v;seen[v]=true end
                end
                prev.route[field],prev.seen=list,seen
                if prev.block then
                    prev.block[field]={}
                    for n,v in ipairs(list) do prev.block[field][n]=v end
                end
            end
            for _,v in ipairs(route[field]) do
                if not prev.seen[v] then
                    prev.route[field][#prev.route[field]+1]=v
                    if prev.block then prev.block[field][#prev.block[field]+1]=v end
                    prev.seen[v]=true
                end
            end
        else
            if block then out[#out+1]=block end
            out[#out+1]=route
            prev=cur
        end
        i=i+1
    end
    return out
end
