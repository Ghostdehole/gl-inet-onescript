#!/bin/sh
set -eu
umask 077
parent=$(cd "$1" && pwd -P)
catalog=$(cd "$2" && pwd -P)
h=$3
t=$(mktemp -d "$parent/policy-test.XXXXXXXX")
trap 'cd "$parent"; rm -rf "$t"' EXIT
cd "$t"
mkdir a b upgrade fresh da db
cat > upgrade/passwall2 <<'UCI'
config global 'owner'
 option node 'Shunt'
config global_rules 'rules'
config nodes 'Shunt'
 option protocol '_shunt'
 option shunt_group 'CN'
 option default_node 'Example'
config nodes 'Example'
 option remarks 'local-test'
UCI
cp upgrade/passwall2 fresh/passwall2
ln -s "$catalog/catalog.json" a/catalog.json
ln -s "$catalog/catalog.json" b/catalog.json
lua - "$t" "$catalog" <<'LUA'
local j=require('luci.jsonc')
local f=assert(io.open(arg[2]..'/policy.json','rb'))
local raw=f:read('*a');f:close()
local function create(folder,ids)
 local arr=assert(j.parse(raw))
 for i,id in ipairs(ids) do arr[#arr+1]={id='PfTest'..id,label=id,rank=900000+i,position='before_proxyfront',outbound='direct',domains={'full:'..id:lower()..'.invalid'},ips={}} end
 local o=assert(io.open(arg[1]..'/'..folder..'/policy.json','wb'));o:write(j.stringify(arr));o:close()
end
create('a',{'First','Second','Retired'});create('b',{'Second','First','New'})
LUA
lua "$h" config "$t/upgrade" "$t/da" "$t/a"
lua "$h" ads "$t/upgrade" "$t/da" present "$t/a"
lua "$h" config "$t/fresh" "$t/db" "$t/b"
lua "$h" ads "$t/fresh" "$t/db" present "$t/b"
# Reproduce the old installer layout on a real UCI cursor before upgrading.
lua - "$t" <<'LUA'
local u=require('uci').cursor(arg[1]..'/upgrade',arg[1]..'/da')
local n,i={},0
u:foreach('passwall2',nil,function(r)n[r['.name']]=i;i=i+1 end)
assert(n.PfWechat==n.PfLocalDirect+1 and n.PfEduDirect==n.PfWechat+1 and n.PfAdsSafe==n.PfEduDirect+1)
assert(u:reorder('passwall2','PfWechat',n.PfAdsSafe))
assert(u:commit('passwall2'))
-- Compare with a fresh install that has the same local selection immediately
-- after the pair. The retired and newly inserted rows must not drag it along.
for _,spec in ipairs({{'upgrade','da','PfTestSecond'},{'fresh','db','PfTestFirst'}}) do
 local cur=require('uci').cursor(arg[1]..'/'..spec[1],arg[1]..'/'..spec[2])
 local index,count=nil,0
 cur:foreach('passwall2',nil,function(r)
    if r['.name']==spec[3] then index=count end
    count=count+1
 end)
 assert(cur:set('passwall2','PfOptional3','shunt_rules'))
 assert(cur:set('passwall2','PfOptional3','group','CN'))
 assert(cur:set('passwall2','PfOptional3','domain_list','full:optional3.invalid'))
 assert(cur:set('passwall2','Shunt','PfOptional3','Example'))
 assert(cur:reorder('passwall2','PfOptional3',assert(index)+1))
 assert(cur:commit('passwall2'))
end
LUA
lua "$h" sync "$t/upgrade" "$t/da" "$t/a" "$t/b" update "$t/ledger"
lua "$h" ads "$t/upgrade" "$t/da" present "$t/b"
lua "$h" ads "$t/upgrade" "$t/da" present "$t/b"
lua "$h" semantic "$t/upgrade" "$t/da" > "$t/after"
lua "$h" semantic "$t/fresh" "$t/db" > "$t/expected"
cmp -s "$t/after" "$t/expected"
echo 'PASS native UCI whole policy and order identical after adding, retiring and reordering test rules across fresh and upgraded configurations'
