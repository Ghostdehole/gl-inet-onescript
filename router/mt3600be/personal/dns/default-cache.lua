-- Called only by the verified global sing-box shunt generator.
return function(dns)
    if dns.final ~= "remote" or dns.disable_cache or dns.disable_expire or dns.client_subnet
        or (dns.optimistic and (type(dns.optimistic) ~= "table" or dns.optimistic.enabled ~= false)) then return end
    for _,s in ipairs(dns.servers) do if s.type == "fakeip" then return end end
    local tail = dns.rules[#dns.rules]
    if not tail or tail.server ~= "remote" or tail.disable_cache ~= true then return end
    if tail.rewrite_ttl ~= nil and tail.rewrite_ttl ~= 30 then return end
    for k in pairs(tail) do
        if k ~= "server" and k ~= "disable_cache" and k ~= "rewrite_ttl" then return end
    end
    tail.disable_cache = nil
    tail.rewrite_ttl = nil
end
