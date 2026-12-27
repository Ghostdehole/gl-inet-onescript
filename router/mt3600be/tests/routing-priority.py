"""Exercise first-match protection and DNS exits using the in-memory Lua 5.1 fixture."""
from pathlib import Path
import runpy


fixture = runpy.run_path(str(Path(__file__).with_name('routing-runtime.py')))
generate, verify, tagged, reject, each, lua, table = (
    fixture[k] for k in ('generate', 'verify', 'tagged', 'reject', 'each', 'lua', 'table'))
wx = 'rr2.split.PfWechat.names'
wxip = 'rr2.split.PfWechat.ranges'
bistu = 'rr2.split.PfEducationBistu.names'
chaoxing = 'rr2.group.PfEducationChaoxing'
software = 'rr2.group.PfOptQihooHome'
youtube = 'rr2.group.PfYoutube'
world = 'rr2.split.dns-public-world.names'
choices = {'PfYoutube': 'other', 'PfOptQihooHome': '_blackhole', 'PfYoutubeMusic': 'other'}
remove, insert = lua.eval('table.remove'), lua.eval('table.insert')


def move(c, layer, key, before):
    rows = c[layer].rules
    row = remove(rows, tagged(c, layer, key)[-1][0])
    insert(rows, tagged(c, layer, before)[-1][0], row)


def invalid(change, triple=False):
    conf, _, opts = generate(choices, family=('UseIP', 'UseIP'), quic=False, triple=triple)
    change(conf)
    # The read-back health check no longer has the renderer's local_rules table.
    reject(verify, conf, '/fixture', opts)


def priority():
    for layer in ('route', 'dns'):
        for key in (bistu, chaoxing, software, 'rr2.group.PfYoutubeMusic'):
            invalid(lambda c: move(c, layer, key, wx))
        invalid(lambda c: move(c, layer, software, bistu))
        invalid(lambda c: move(c, layer, 'rr2.group.PfYoutubeMusic', 'rr2.group.PfAdsSafe'))
    invalid(lambda c: move(c, 'route', wxip, 'rr2.network.dot-doq'))
    invalid(lambda c: setattr(tagged(c, 'route', wx)[0][1], 'network', 'tcp'))
    invalid(lambda c: setattr(tagged(c, 'route', wxip)[0][1], 'invert', True))
    invalid(lambda c: setattr(c.outbounds[1], 'type', 'socks'))
    invalid(lambda c: insert(c.route.rules, 3, table(dict(action='reject', domain=['pay.weixin.qq.com']))))
    invalid(lambda c: insert(c.dns.rules, 2, table(dict(action='predefined', rcode='NXDOMAIN',
                                                        domain=['pay.weixin.qq.com']))))
    # Move a single tag between compacted blocks without disturbing any other selector.
    def compacted(c):
        source = tagged(c, 'dns', bistu)[0][1].rule_set
        remove(source, each(source).index(bistu) + 1)
        insert(tagged(c, 'dns', wx)[0][1].rule_set, bistu)

    invalid(compacted, triple=True)
    print('PASS protected WeChat, campus, optional software, advertising and service order')


def exits():
    def wrong_detour(c):
        for server in each(c.dns.servers):
            if server.detour == 'other':
                server.detour = 'proxy'

    invalid(lambda c: remove(c.dns.rules, 1))
    invalid(lambda c: setattr(c.dns.servers[1], 'detour', 'proxy'))
    invalid(lambda c: setattr(tagged(c, 'dns', world)[0][1], 'invert', True))
    invalid(lambda c: setattr(tagged(c, 'dns', software)[0][1], 'query_type', table(['AAAA'])))
    invalid(lambda c: remove(c.dns.rules, tagged(c, 'dns', youtube)[0][0]))
    invalid(lambda c: setattr(c.dns.rules[len(c.dns.rules)], 'server', 'rr2-remote-2'))
    invalid(lambda c: setattr(tagged(c, 'dns', world)[0][1], 'server', 'rr2-remote-2'))
    invalid(lambda c: setattr(tagged(c, 'dns', youtube)[0][1], 'server', 'remote'))
    for triple in (False, True):
        invalid(wrong_detour, triple)
        for version, expected in [(None, 'proxy'), ('4a', 'other')]:
            source = generate(choices, source_only=True)
            primary, second = source['outbounds'][1:]
            second['server_port'] = primary['server_port']
            if version:
                second['version'] = version
            opts = fixture['settings'].decode(fixture['settings'].bits(fixture['settings'].defaults))
            opts.triple_dns = triple
            c, stats = fixture['render'](table(source), '/fixture', opts, None, fixture['dns'],
                                         None, fixture['baseline'])
            assert verify(c, '/fixture', opts) == stats.assets
            resolvers = {s.tag: s.detour for s in each(c.dns.servers)}
            assert resolvers[tagged(c, 'dns', youtube)[-1][1].server] == expected
    print('PASS default, endpoint and per-service DNS exits with single and triple DNS')


def bootstrap():
    for nodes in ([], [dict(address='192.0.2.9'), dict(address='2001:db8::9')],
                  [dict(address='NODE.INVALID.', download_address='mirror.invalid'), dict(address='node.invalid')]):
        source = generate(choices, source_only=True)
        source['dns']['servers'][0]['detour'] = 'direct'
        source['outbounds'][0]['routing_mark'] = 255
        lua.globals().mock.nodes = table(nodes)
        named = len(nodes) > 0 and 'download_address' in nodes[0]
        if named:
            source['outbounds'][1]['server'] = 'node.invalid'
        opts = fixture['settings'].defaults
        c, stats = fixture['render'](table(source), '/fixture', opts, None, fixture['dns'],
                                     None, fixture['baseline'])
        assert verify(c, '/fixture', opts) == stats.assets
        assert each(c.dns.rules[2].domain) == (['mirror.invalid', 'node.invalid'] if named else [])
        if named:
            c.outbounds[2].domain_resolver.server = 'remote'
            reject(verify, c, '/fixture', opts)
    print('PASS direct ADG, literal addresses and exact node bootstrap names')


if __name__ == '__main__':
    priority()
    exits()
    bootstrap()
