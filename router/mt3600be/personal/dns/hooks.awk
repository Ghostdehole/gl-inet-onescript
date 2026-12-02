# Generate either known hook from the administrator's own stock generator.
# The caller authenticates the input and both outputs by SHA-256.
$0 == "\t\tlocal dns_in_inbound = {" {
    ++anchors
    print "\t\tif (var.flag == \"acl_default\" or var.flag == \"global\") and remote_dns_detour == \"remote\" then"
    if (cache) {
        print "\t\t\tif var.node and api.uci_get_c(var.node, \"protocol\") == \"_shunt\" then"
        print "\t\t\t\tdofile(\"/usr/share/passwall2/mt3600be_default_cache.lua\")(dns)"
        print "\t\t\tend"
    }
    print "\t\t\tdofile(\"/usr/share/passwall2/mt3600be_dns.lua\")(dns)"
    print "\t\tend"
}
{ print }
END { if (anchors != 1) exit 1 }
