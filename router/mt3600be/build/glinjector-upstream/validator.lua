-- GL firmware checks this table before dispatching RPC methods.
local function slot(value)
    return value == "bg_login" or value == "bg_home"
end
local function extension(value)
    return type(value) == "string" and
        ({jpg=true,png=true,apng=true,gif=true})[value:lower()] == true
end
return {
    get_config = {},
    set_config = {json=function(v) return type(v) == "string" and #v <= 65536 and v:match("^%s*{") ~= nil end},
    prepare_upload = {prefix=slot},
    upload_image = {prefix=slot, id=function(v) return type(v) == "string" and #v == 32 and v:match("^[0-9a-f]+$") ~= nil end,
        ext=extension}
}
