"""Send application data through the core to distinct loopback SOCKS sinks.

Keep the rendered routing table. Never open the original outbounds. Each
listener consumes a payload, including for UDP, without forwarding it.
"""
from contextlib import ExitStack
from ipaddress import ip_address
import json
import re
import secrets
import selectors
import socket
import ssl
import struct
import subprocess
import threading
import time


LOOP = '127.0.0.1'


def bound(udp=False):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM if udp else socket.SOCK_STREAM)
    s.bind((LOOP, 0))
    s.settimeout(3)
    if not udp:
        s.listen()
    return s


def address(name, port):
    try:
        ip = ip_address(name)
    except ValueError:
        host = name.encode('ascii')
        head = b'\x03' + bytes([len(host)]) + host
    else:
        head = (b'\x01' if ip.version == 4 else b'\x04') + ip.packed
    return head + struct.pack('!H', port)


def receive(sock, size):
    result = bytearray()
    while len(result) < size:
        part = sock.recv(size - len(result))
        if not part:
            raise EOFError('unexpected SOCKS close')
        result.extend(part)
    return bytes(result)


def consume(listener, udp, data):
    with listener.accept()[0] as c:
        c.settimeout(3)
        assert receive(c, 1) == b'\x05'
        assert 0 in receive(c, receive(c, 1)[0])
        c.sendall(b'\x05\x00')
        header = receive(c, 4)
        assert header[:3] == (b'\x05\x03\x00' if udp else b'\x05\x01\x00')
        length = receive(c, 1)[0] if header[3] == 3 else {1: 4, 4: 16}[header[3]]
        receive(c, length + 2)
        if udp:
            with bound(True) as sink:
                c.sendall(b'\x05\x00\x00' + address(*sink.getsockname()))
                packet, src = sink.recvfrom(65535)
                assert src[0] == LOOP and packet[:3] == bytes(3)
                length = packet[4] + 1 if packet[3] == 3 else {1: 4, 4: 16}[packet[3]]
                assert packet[6 + length:] == data
        else:
            c.sendall(b'\x05\x00\x00' + address(*listener.getsockname()))
            assert receive(c, len(data)) == data


def payload(protocol, name):
    if protocol == 'tls':
        outgoing = ssl.MemoryBIO()
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT).wrap_bio(
            ssl.MemoryBIO(), outgoing, server_hostname=name)
        try:
            tls.do_handshake()
        except ssl.SSLWantReadError:
            return outgoing.read()
        raise AssertionError('expected a TLS ClientHello')
    if protocol == 'http':
        return f'GET / HTTP/1.1\r\nHost: {name}\r\nConnection: close\r\n\r\n'.encode()
    if protocol == 'stun':
        return bytes.fromhex('000100002112a442') + secrets.token_bytes(12)
    assert protocol == 'udp'
    return bytes.fromhex('ee007744121219ffa100000100010000')


def send(peer, datagrams, target, data):
    peer.sendall(b'\x05\x01\x00')
    assert receive(peer, 2) == b'\x05\x00'
    if datagrams is None:
        peer.sendall(b'\x05\x01\x00' + target + data)
        return
    peer.sendall(b'\x05\x03\x00' + address(*datagrams.getsockname()))
    assert receive(peer, 4) == b'\x05\x00\x00\x01'
    host = socket.inet_ntoa(receive(peer, 4))
    port = struct.unpack('!H', receive(peer, 2))[0]
    assert host == LOOP
    datagrams.sendto(bytes(3) + target + data, (host, port))


def replay(core, route, cases):
    """Return the observed lane and actual matched row for every input."""
    with ExitStack() as stack:
        ready = stack.enter_context(selectors.DefaultSelector())
        outputs = []
        for tag in sorted({route['final']} | {r['outbound'] for r in route['rules'] if 'outbound' in r}):
            listener = stack.enter_context(bound())
            ready.register(listener, selectors.EVENT_READ, tag)
            outputs.append(dict(type='socks', tag=tag, version='5', server=LOOP,
                                server_port=listener.getsockname()[1]))
        assert all(s['type'] == 'local' and s['format'] == 'binary' for s in route['rule_set'])
        unused = stack.enter_context(bound(True))
        with bound() as reserved:
            addr = reserved.getsockname()
        cfg = dict(log=dict(level='debug', timestamp=False),
                   inbounds=[dict(type='socks', tag='tproxy', listen=LOOP, listen_port=addr[1])],
                   outbounds=outputs,
                   dns=dict(servers=[dict(type='udp', tag='loop', server=LOOP,
                                          server_port=unused.getsockname()[1])], final='loop'),
                   route=dict(rules=route['rules'], rule_set=route['rule_set'],
                              final=route['final'], default_domain_resolver='loop'))
        proc = subprocess.Popen([core, 'run', '-c', 'stdin'], stdin=subprocess.PIPE,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        logs = []

        def collect():
            for line in proc.stdout:
                logs.append(re.sub(r'\x1b\[[0-9;]*m', '', line.decode('utf-8', 'replace').strip()))

        thread = threading.Thread(target=collect, daemon=True)
        thread.start()
        results = []
        try:
            proc.stdin.write(json.dumps(cfg).encode())
            proc.stdin.close()
            deadline = time.monotonic() + 20
            while not any('sing-box started' in s for s in logs):
                assert proc.poll() is None and time.monotonic() < deadline, logs[-3:]
                time.sleep(.015)
            for protocol, destination, hostname, port in cases:
                udp = protocol in ('udp', 'stun')
                data = payload(protocol, hostname)
                offset = len(logs)
                with socket.create_connection(addr, timeout=3) as peer, bound(True) as datagrams:
                    send(peer, datagrams if udp else None, address(destination, port), data)
                    deadline = time.monotonic() + 4
                    lane = None
                    while time.monotonic() < deadline:
                        assert proc.poll() is None, logs[-3:]
                        if lane is None:
                            hits = ready.select(.01)
                            if hits:
                                assert len(hits) == 1
                                key = hits[0][0]
                                consume(key.fileobj, udp, data)
                                lane = key.data
                        else:
                            time.sleep(.002)
                        lines = logs[offset:]
                        matches = [(int(m[1]), m[2]) for s in lines if
                                   (m := re.search(r'router: match\[(\d+)\].*? => (route\([^)]+\)|reject)', s))]
                        assert len(matches) <= 1, lines
                        if matches and matches[0][1] == 'reject':
                            assert lane is None
                            lane = 'reject'
                            break
                        if lane and (matches or any('outbound/socks[' + lane + ']' in s for s in lines)):
                            break
                    else:
                        raise AssertionError((protocol, destination, port, logs[offset:]))
                    if matches:
                        assert matches[0][1] == ('reject' if lane == 'reject' else f'route({lane})')
                    else:
                        assert lane == route['final']
                    if protocol != 'udp':
                        assert any('protocol: ' + protocol in s for s in lines), lines
                    results.append((lane, matches[0][0] if matches else None))
            unused.setblocking(False)
            try:
                unused.recv(32)
            except BlockingIOError:
                pass
            else:
                raise AssertionError('unexpected DNS activity during route checks')
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
            thread.join(timeout=2)
            proc.stdout.close()
        return results


def check_routes(core, config, flags):
    stun = 'reject' if flags['reject_foreign_stun'] else 'proxy'
    quic = 'reject' if flags['block_foreign_quic'] else 'video'
    cn, world, other = (flags['encrypted_dns_' + k] for k in ('cn','world','853'))
    cases = [
        # Host, IP and naked encrypted transport. Known servers must win over port 853.
        ('tls', '114.114.114.114', 'dns.alidns.com', 443, cn),
        ('tls', '114.114.114.114', 'doh.pub', 443, cn),
        ('tls', '114.114.114.114', 'dot.pub', 853, cn),
        ('udp', '223.5.5.5', None, 443, cn),
        ('udp', '223.6.6.6', None, 853, cn),
        ('udp', '119.29.29.29', None, 853, cn),
        ('tls', '114.114.114.114', 'dns.google', 853, world),
        ('tls', '114.114.114.114', 'cloudflare-dns.com', 443, world),
        ('tls', '223.5.5.5', 'dns.google', 443, world),
        ('udp', '8.8.8.8', None, 853, world),
        ('udp', '1.1.1.1', None, 443, world),
        ('udp', '9.9.9.9', None, 853, world),
        ('tls', '114.114.114.114', 'unlisted.invalid', 853, other),
        ('udp', '114.114.114.114', None, 853, other),
        ('tls', '114.114.114.114', 'www.youtube.com', 443, 'video'),
        ('http', '8.8.4.123', 'pay.weixin.qq.com', 80, 'direct'),
        ('tls', '114.114.114.114', 'connectivitycheck.gstatic.com', 443, 'proxy'),
        ('tls', '8.8.4.123', 'www.bistu.edu.cn', 443, 'direct'),
        ('tls', '8.8.4.123', 'www.bilibili.com', 443, 'direct'),
        ('tls', '114.114.114.114', 'www.alipayhk.com', 443, 'proxy'),
        ('tls', 'cms.iproyal.com', 'cms.iproyal.com', 443, 'proxy'),
        ('stun', 'stun.weixin.qq.com', None, 3478, 'direct'),
        ('stun', '119.29.29.98', None, 3478, 'direct'),
        ('stun', 'stun.l.google.com', None, 19302, stun),
        ('stun', '114.114.114.114', None, 26892, stun),
        ('udp', '114.114.114.114', None, 3478, stun),
        ('udp', 'www.youtube.com', None, 443, quic),
        ('udp', 'www.bilibili.com', None, 443, 'direct'),
        ('udp', 'pay.weixin.qq.com', None, 443, 'direct'),
    ]
    if flags['extra_ads']:
        cases.append(('tls', '114.114.114.114', 'cm.bilibili.com', 443, 'reject'))
    actual = replay(core, config['route'], [c[:4] for c in cases])
    assert len(actual) == len(cases)
    for case, (lane, row) in zip(cases, actual):
        assert lane == case[4], (flags, case, lane, row)
        # Earlier feeds only remove the ad false positive for this site.
        # Their permitted result is the proxy fallback, never a block.
        if case[2] != 'cms.iproyal.com':
            assert row is not None, (flags, case, lane)
    return len(actual)
