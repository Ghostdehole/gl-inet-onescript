# Adapt the known vendor LuCI chart. Require each splice to match exactly once.
function replace(old, new,    at,tail) {
    at = index(source, old)
    if (!at) exit 1
    tail = substr(source, at + length(old))
    if (index(tail, old)) exit 1
    source = substr(source, 1, at - 1) new tail
}
function cut_between(start, end,    a,b) {
    a = index(source, start)
    b = index(source, end)
    if (!a || b <= a) exit 1
    replace(substr(source, a, b-a), "")
}
{ source = source $0 "\n" }
END {
    replace("return view.extend({", "'require uci';const upstream = {")
    # Keep the upstream graph and scan table. The GL current channel is shown
    # separately, since a local AP has no measured receive signal from itself.
    cut_between("if(band+'g'==radio.dev.get('band'))", "for(let k in scanCache)")
    replace("Promise.all([radio.dev.getScanList(),this.callInfo(radio.dev.getName())]).then(L.bind(function([results,local_wifi])", "radio.dev.getScanList().then(L.bind(function(results)")
    replace("if(!radio.loadedOnce){radio.loadedOnce=true;poll.stop();}", "")
    cut_between("chan_analysis.tab.addEventListener('cbi-tab-active'", "},handleScanRefresh()")
    cut_between("load(){return Promise.all([this.loadSVG", "render([svg,wifiDevs])")
    replace("'click':ui.createHandlerFn(this,'handleScanRefresh')", "'disabled':Object.keys(wifiDevs).length ? null : true,'click':ui.createHandlerFn(this,'handleScanRefresh')")
    replace("E('em',{class:'spinning'},_('Starting wireless scan...'))", "E('em',{},this.strings.waiting)")
    replace("requestAnimationFrame(L.bind(this.create_channel_graph,this,graph_data,bands[band].channels,band));", "this.prepareGraph(graph_data,bands[band].channels,band);")
    replace("this.pollFn=L.bind(this.handleScanRefresh,this);poll.add(this.pollFn);return E('div',{},[h2,tabs]);", "return E('div',{},[h2,this.localChannels(),tabs]);")
    replace("handleReset:null});", "handleReset:null};")
    printf "%s", source
}
