'use strict';

// Keep LuCI's actual script loader. The shell and ubus replies contain no
// session or device data and are used only by the isolated browser tests.
function wrap(fragment) {
    return `<!doctype html><html><meta charset="utf-8"><body><div id="indicators"></div>
<script src="/luci-static/resources/cbi.js"></script><script src="/luci-static/resources/luci.js?v=stock"></script>
<script>window.L = new LuCI({resource:'/luci-static/resources',media:'/luci-static/bootstrap',documentroot:'/www',
scriptname:'/cgi-bin/luci',ubuspath:'/ubus',requestpath:['admin','services'],nodespec:{satisfied:true,readonly:false},
sessionid:'00000000000000000000000000000000',token:'fixture'});</script>
<div id="maincontent">${fragment}</div></body></html>`;
}
function emptyRpc(data) {
    const reply = msg => ({jsonrpc:'2.0',id:msg.id,result:msg.method === 'list' ? {} : [0,{}]});
    return Array.isArray(data) ? data.map(reply) : reply(data);
}
module.exports = { wrap, emptyRpc };
