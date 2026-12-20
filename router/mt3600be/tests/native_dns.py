"""Exercise the generated router DNS rules in real sing-box without public lookups."""
from contextlib import ExitStack
from copy import deepcopy
import json
import secrets
import selectors
import socket
import struct
import subprocess
import threading
import time


def altered_configs(conf):
    """Change one decision in a valid, triple-DNS, UDP-443 guarded fixture."""
    def change(op):
        c = deepcopy(conf)
        dns = c['dns']['rules']
        route = c['route']['rules']
        idx = next(i for i, r in enumerate(route) if r.get('port') == 443 and r.get('network') == 'udp')
        op(dns, route, idx, c['dns']['servers'])
        return c

    def swap(d, *_):
        d[-7]['server'], d[-4]['server'] = d[-4]['server'], d[-7]['server']

    def ahead(d, routes, *_):
        idx = next(i for i, r in enumerate(routes) if r.get('protocol') == 'stun')
        routes.insert(2, routes.pop(idx))

    def switch(d, _, i, servers):
        d[-1]['server'] = next(s['tag'] for s in servers if s['server'] == '9.9.9.9' and s['detour'] == 'video')

    def protocol(d, _, i, servers):
        next(s for s in servers if s['server'] == '8.8.8.8')['type'] = 'tls'

    def inline(d, *_):
        next(r for r in d if r.get('server') == 'direct' and 'rule_set' in r)['domain_keyword'] = ['example']

    for op in (
        swap, ahead, switch, protocol, inline,
        lambda d, r, *_: r.insert(2, r.pop(next(i for i,x in enumerate(r)
            if 'rr2.network.dot-doq' in x.get('rule_set',[])))),
        lambda d, r, *_: next(x for x in r if 'rr2.split.dns-public-world.ranges'
            in x.get('rule_set',[])).update(action='route',outbound='direct'),
        lambda d, *_: next(x for x in d if 'rr2.split.dns-public-cn.names'
            in x.get('rule_set',[])).update(rcode='NOERROR'),
        lambda d, *_: d.insert(1, dict(action='route', server='direct', domain_suffix=['invalid'])),
        lambda d, *_: d.insert(1, dict(action='route', server='direct', domain=[])),
        lambda d, *_: d.pop(-6),
        lambda d, *_: d[-1].update(domain_suffix=['invalid']),
        lambda d, *_: d[-7].update(server='mt3600be-quad9-remote'),
        lambda d, *_: d.insert(1, dict(action='route', server='remote', domain=['weixin.qq.com'])),
        lambda d, *_: d.__setitem__(slice(1, 1), deepcopy(d[-7:])),
        lambda d, r, i, _: r.pop(i),
        lambda d, r, *_: r.insert(2, dict(action='reject', network='udp', port=443)),
        lambda d, r, i, _: r[i].update(rule_set=['rr2.split.PfWechat.names']),
    ):
        yield change(op)


def listen():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind(('127.0.0.1', 0))
    return sock


def question(host):
    labels = b''.join(bytes([len(label)]) + label.encode('ascii') for label in host.split('.'))
    return secrets.token_bytes(2) + struct.pack('!HHHHH', 256, 1, 0, 0, 0) + labels + b'\0\0\1\0\1'


def serve(ports, seen, done):
    while not done.is_set():
        for key, _ in ports.select(0.025):
            data, sender = key.fileobj.recvfrom(4096)
            end = data.index(b'\0', 12) + 5
            route, step = key.data
            name = data[12:end-5]
            seen.append((name, route, step))
            label = name[1:1+name[0]]
            failures = {b'retry': 1, b'twice': 2, b'down': 3}.get(label, 0)
            code = 3 if label == b'absent' else 2 if 0 < step <= failures else 0
            head = data[:2] + struct.pack('!HHHHH', 0x8180 | code, 1, int(not code), 0, 0)
            body = b'' if code else b'\xc0\x0c' + struct.pack('!HHIH', 1, 1, 15, 4) + bytes([192, 0, 2, step])
            key.fileobj.sendto(head + data[12:end] + body, sender)


def check_dns(core, tmp, config, flags):
    # Only the resolver sockets are replaced. Keep real rules, compaction,
    # local SRS and server tags. Never pass subscription data or proxy credentials.
    triple = flags['triple_dns']
    seen, done = [], threading.Event()
    with ExitStack() as stack:
        ports = stack.enter_context(selectors.DefaultSelector())
        dns = dict(rules=config['dns']['rules'], final=config['dns']['final'], disable_cache=True, servers=[])
        for item in config['dns']['servers']:
            sock = stack.enter_context(listen())
            level = ['127.0.0.1', '1.1.1.1', '8.8.8.8', '9.9.9.9'].index(item['server'])
            detour = item.get('detour', 'adg')
            assert (detour == 'adg') == (level == 0)
            ports.register(sock, selectors.EVENT_READ, (detour, level))
            dns['servers'].append(dict(type='udp', server='127.0.0.1', server_port=sock.getsockname()[1], tag=item['tag']))
        sets = config['route']['rule_set']
        assert all(x['type'] == 'local' and x['format'] == 'binary' for x in sets)
        client = stack.enter_context(listen())
        with listen() as reserved:
            addr = reserved.getsockname()
        cfg = dict(dns=dns, log=dict(disabled=True),
                   inbounds=[dict(type='direct', network='udp', listen=addr[0], listen_port=addr[1])],
                   route=dict(rule_set=sets, default_domain_resolver=config['route']['default_domain_resolver'],
                              rules=[dict(action='hijack-dns')]))
        path = tmp/'loopback-dns.json'
        path.write_text(json.dumps(cfg), encoding='utf-8')
        thread = threading.Thread(target=serve, args=(ports, seen, done), daemon=True)
        process = subprocess.Popen([core, 'run', '-c', path])
        thread.start()
        tests = [
            ('example-node.invalid', 'adg', [0], 0),
            ('child.example-node.invalid', 'proxy', [1], 0),
            ('stun.weixin.qq.com', 'adg', [0], 0),
            ('pay.weixin.qq.com', 'adg', [0], 0),
            ('servicewechat.com', 'adg', [0], 0),
            ('www.bistu.edu.cn', 'adg', [0], 0),
            ('passport2.chaoxing.com', 'adg', [0], 0),
            ('www.bilibili.com', 'adg', [0], 0),
            ('video.cm.bilibili.com', 'adg', [0], 0),
            ('connectivitycheck.gstatic.com', 'proxy', [1], 0),
            ('stun.l.google.com', 'proxy', [1], 0),
            ('auth.openai.com', 'proxy', [1], 0),
            ('www.youtube.com', 'video', [1], 0),
            ('cms.iproyal.com', 'proxy', [1], 0),
            ('unclassified.invalid', 'proxy', [1], 0),
            ('absent.invalid', 'proxy', [1], 3),
            ('down.invalid', 'proxy', [1, 2, 3] if triple else [1], 2),
        ]
        if flags['extra_ads']:
            tests.append(('cm.bilibili.com', None, [], 3))
        for host, key in [('dns.alidns.com','cn'), ('doh.pub','cn'), ('dot.pub','cn'),
                          ('dns.google','world'), ('cloudflare-dns.com','world'),
                          ('dns.quad9.net','world'), ('dns.adguard-dns.com','world')]:
            decision = flags['encrypted_dns_' + key]
            expected = {'direct': ('adg', [0], 0), 'proxy': ('proxy', [1], 0), 'reject': (None, [], 3)}
            tests.append((host, *expected[decision]))
        if flags['firefox_canary']:
            tests.append(('use-application-dns.net', None, [], 3))
        if triple:
            tests.extend([('retry.invalid', 'proxy', [1, 2], 0),
                          ('twice.invalid', 'proxy', [1, 2, 3], 0),
                          ('twice.youtube.com', 'video', [1, 2, 3], 0)])
        try:
            # Retry only the initial query while the process loads the SRS.
            for number, (host, detour, steps, code) in enumerate(tests):
                packet = question(host)
                limit = time.monotonic() + 15
                client.settimeout(3 if number else 0.4)
                while True:
                    assert process.poll() is None and thread.is_alive()
                    client.sendto(packet, addr)
                    try:
                        answer, sender = client.recvfrom(4096)
                        break
                    except (TimeoutError, ConnectionResetError):
                        if number or time.monotonic() >= limit:
                            raise
                assert sender == addr and answer[:2] == packet[:2] and answer[3] & 15 == code, (flags, host, answer[3] & 15)
                if not code:
                    assert answer[-4:] == bytes([192, 0, 2, steps[-1]]), host
                events = [(via, level) for name, via, level in seen if name == packet[12:-5]]
                assert events == [(detour, step) for step in steps], (host, events)
            assert len(seen) == sum(len(row[2]) for row in tests)
        finally:
            done.set()
            thread.join(timeout=2)
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
        return len(tests)
