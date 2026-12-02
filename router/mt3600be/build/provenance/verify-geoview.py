"""Authenticate each feed index, then check the package metadata and enumerated file hashes."""
import hashlib
import pathlib
import struct
import zlib

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec

HERE = pathlib.Path(__file__).resolve().parent
KEY = (HERE / 'passwall.pub').read_bytes()
if hashlib.sha256(KEY).hexdigest() != '52802b143489214e13b78f96599a147a638205cc22d9dd6d71229504e38ddc00':
    raise ValueError('unexpected key')
pub = serialization.load_pem_public_key(KEY)

def readblocks(path):
    raw = path.read_bytes()
    if raw.startswith(b'ADBd'):
        raw = zlib.decompress(raw[4:], -15)
    if not raw.startswith(b'ADB.'):
        raise ValueError('unknown ADB encoding')
    pos = 8
    blocks = []
    while pos < len(raw):
        sizeword, = struct.unpack_from('<I', raw, pos)
        kind, size = sizeword >> 30, sizeword & 0x3fffffff
        if size < 4 or pos + size > len(raw) or kind == 3:
            raise ValueError('invalid block')
        blocks.append((kind, memoryview(raw)[pos+4:pos+size]))
        pos += (size+7) & ~7
    return raw[4:8], blocks

def val(db, tag):
    ty, at = tag >> 28, tag & 0x0fffffff
    if not tag:
        return None
    if ty in (13,14):
        n, = struct.unpack_from('<I',db,at)
        return [0,*struct.unpack_from(f'<{n-1}I',db,at+4)]
    if ty in (8,9,10):
        length = 1<<(ty-8)
        n = int.from_bytes(db[at:at+length],'little')
        return bytes(db[at+length:at+length+n])
    if ty == 1:
        return at
    if ty in (2,3):
        return struct.unpack_from('<I' if ty == 2 else '<Q',db,at)[0]
    raise ValueError('unknown ADB type')

def root(db):
    return val(db,struct.unpack_from('<I',db,4)[0])

def repo_records(index, key=pub):
    schema, blocks = readblocks(index)
    assert schema == b'indx' and blocks[0][0] == 0
    db = blocks[0][1]
    sig = next(bytes(payload) for kind,payload in blocks if kind == 1)
    assert sig[:2] == bytes([0,4])
    key.verify(sig[18:],schema + sig[:18] + hashlib.sha512(db).digest(),ec.ECDSA(hashes.SHA512()))
    records={}
    for tag in val(db,root(db)[2])[1:]:
        pkg = val(db,tag)
        k = '-'.join(val(db,pkg[i]).decode() for i in (1,2))+'.apk'
        records[k] = val(db,pkg[3])
    return records

def verify_pkg(pkg, identity):
    schema, blocks=readblocks(pkg)
    assert schema == b'pckg' and blocks[0][0] == 0
    db = blocks[0][1]
    assert hashlib.sha256(db).digest()[:len(identity)] == identity and len(identity)>=20, pkg.name
    files = {}
    for di,dtag in enumerate(val(db, root(db)[2])[1:],1):
        d=val(db,dtag)
        if len(d)<=3 or not d[3]:
            continue
        for fi,ftag in enumerate(val(db,d[3])[1:],1):
            f=val(db,ftag)
            if len(f)<=5 or not f[5] or (len(f)>6 and f[6]):
                continue
            expected=val(db,f[5]); size=val(db,f[3]) if len(f)>3 and f[3] else 0
            if size:
                files[(di,fi)]=expected,size
    for kind,payload in blocks[1:]:
        if kind == 2:
            ident=struct.unpack_from('<II',payload)
            expected,size=files.pop(ident)
            data=payload[8:]
            assert size==len(data) and hashlib.sha256(data).digest()==expected
    assert not files


if __name__ == '__main__':
    import sys
    package = pathlib.Path(sys.argv[1])
    assert package.name == 'geoview-0.2.9-r1.apk'
    index = HERE / 'geoview-feed.adb'
    assert hashlib.sha256(index.read_bytes()).hexdigest() == '04e33a1aea90ae23edea3999fc8d0fc7a09b6e589b3d30b09e1b71f1852fd553'
    verify_pkg(package, repo_records(index)[package.name])
    print('Verified upstream signed index, APK metadata identity and constituent file digests.')
