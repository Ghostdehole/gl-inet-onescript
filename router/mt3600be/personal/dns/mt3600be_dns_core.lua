-- Applied to the PassWall2 26.12.1-1 global sing-box DNS configuration.
-- Literal upstream IPs do not need a separate bootstrap lookup.
local function copy_rule(rule)
    local result = {}
    for key, value in pairs(rule) do result[key] = value end
    return result
end

-- The router's luci.jsonc encoder emits null for every repeated Lua table.
-- Expand references independently, including matches shared with route.rules.
local function independent(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, child in pairs(value) do result[key] = independent(child) end
    return result
end

local function evaluate(result, original, server, tag, timeout)
    local query = copy_rule(original)
    query.action = "evaluate"
    query.server = server
    query.tag = tag
    query.timeout = timeout
    result[#result + 1] = query
    for _, rcode in ipairs({"NOERROR", "NXDOMAIN"}) do
        result[#result + 1] = {match_response = tag, response_rcode = rcode, action = "respond"}
    end
end

return function(dns)
    local groups, extra = {}, {}
    for _, primary in ipairs(dns.servers) do
        if primary.type == "https" and primary.server == "1.1.1.1"
            and (primary.server_port == nil or primary.server_port == 443)
            and primary.path == "/dns-query"
            and primary.detour and primary.detour ~= "direct" then
            local google = {
                tag = "mt3600be-google-" .. primary.tag, detour = primary.detour,
                type = "https", server = "8.8.8.8", server_port = 443, path = "/dns-query",
                tls = {enabled = true, server_name = "dns.google"}
            }
            local quad9 = {
                tag = "mt3600be-quad9-" .. primary.tag, detour = primary.detour,
                type = "tls", server = "9.9.9.9", server_port = 853,
                tls = {enabled = true, server_name = "dns.quad9.net"}
            }
            groups[primary.tag] = {google.tag, quad9.tag}
            extra[#extra + 1] = google
            extra[#extra + 1] = quad9
        end
    end
    if not next(groups) then return end
    for _, server in ipairs(extra) do dns.servers[#dns.servers + 1] = server end
    local rules = {}
    for index, original in ipairs(dns.rules) do
        local backups = groups[original.server]
        if backups and (original.action == nil or original.action == "route") then
            local prefix = "mt3600be-eval-" .. index .. "-"
            evaluate(rules, original, original.server, prefix .. "1", "2s")
            evaluate(rules, original, backups[1], prefix .. "2", "4s")
            local last = copy_rule(original)
            last.server = backups[2]
            last.timeout = "3s"
            rules[#rules + 1] = last
        else
            rules[#rules + 1] = original
        end
    end
    dns.rules = independent(rules)
end
