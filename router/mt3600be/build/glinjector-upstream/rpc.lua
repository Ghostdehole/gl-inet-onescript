-- GPL-3.0-only. Only these methods are registered in the GL RPC dispatcher.
local settings = dofile("/usr/libexec/glinjector/upstream.lua")
local upload = dofile("/usr/libexec/glinjector/upload.lua")
local json = require "cjson"

return {
    get_config = settings.get_config,
    set_config = function(params)
        assert(type(params) == "table" and type(params.json) == "string" and #params.json <= 65536,
            "Expected appearance JSON")
        assert(params.json:match("^%s*{") and type(json.decode(params.json)) == "table",
            "Expected a JSON object")
        return settings.set_config(params)
    end,
    prepare_upload = upload.prepare,
    upload_image = upload.publish
}
