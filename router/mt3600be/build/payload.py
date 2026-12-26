"""Verify pinned upstream archives and select only the two Linux ARM64 executables."""
import hashlib
import os
from pathlib import Path
import tarfile
import tempfile
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
CORES = [
    ('sing-box', 'https://github.com/SagerNet/sing-box/releases/download/v1.14.11/sing-box-1.14.11-linux-arm64-musl.tar.gz',
     'e3baa266d0cdc3e893802c49464455fc043cf0e2712946ea438d01aad2a0624a',
     'sing-box-1.14.11-linux-arm64-musl/sing-box', '64063d770d2d366090b59e7f66b80f4c30c8f63b7e6a17620ccfe3723972ba74'),
    ('xray', 'https://github.com/XTLS/Xray-core/releases/download/v26.11.9/Xray-linux-arm64-v8a.zip',
     '64ed6858982a7f5eb85d88b811089063bd4f17561f4c8f44e0f1dc8e6f6430be',
     'xray', 'c2d1e66a130556d32089adcf38202fcb6f9027e41fb456cc2cda9a5fabdc093a'),
]
PACKAGES = {
    'geoview-0.2.9-r1.apk': '605222c60c0dce5fd5621818d4d879b74bcf5a568c959e22313a7be986c6b9c3',
    'luci-app-passwall2-26.12.1-r1.apk': 'f82ceccaf316391841c36194486ef2f8f0ffd7832b86ed6946face1134ac5287',
    'luci-i18n-passwall2-zh-cn-26.12.1.apk': '5f31aa84f11973f4dbf0825b79d67af221e112f637f6c1d75d6476d069e64e7c',
}

def verified(path, digest):
    if not path.is_file():
        return False
    with path.open('rb') as file:
        return hashlib.file_digest(file, 'sha256').hexdigest() == digest

def items():
    checks = []
    for name, digest in PACKAGES.items():
        path = ROOT/'personal/packages'/name
        if not verified(path, digest):
            raise ValueError('Pinned APK mismatch: ' + name)
        checks.append(f'{digest}  {name}')
        yield name, path.read_bytes(), 0o644
    cache = Path(os.environ.get('MT3600BE_ASSET_CACHE') or Path.home()/'.cache/mt3600be-op25')
    cache.mkdir(parents=True, exist_ok=True)
    for name, url, digest, member, binary_digest in CORES:
        packed = cache/url.rsplit('/',1)[1]
        if not verified(packed, digest):
            with tempfile.NamedTemporaryFile(dir=cache, delete=False) as tmp:
                part = Path(tmp.name)
            try:
                urllib.request.urlretrieve(url, part)
                if not verified(part, digest):
                    raise ValueError('Upstream archive checksum mismatch: ' + name)
                os.replace(part, packed)
            finally:
                part.unlink(missing_ok=True)
        if packed.suffix == '.zip':
            with zipfile.ZipFile(packed) as archive:
                data, license_text = archive.read(member), archive.read('LICENSE')
        else:
            with tarfile.open(packed,'r:gz') as archive:
                data = archive.extractfile(member).read()
                license_text = archive.extractfile(member.rsplit('/',1)[0]+'/LICENSE').read()
        if hashlib.sha256(data).hexdigest() != binary_digest or data[:6] != b'\x7fELF\x02\x01' or int.from_bytes(data[18:20],'little') != 183:
            raise ValueError('Unexpected executable: ' + name)
        checks.append(f'{binary_digest}  {name}')
        yield name, data, 0o755
        yield 'LICENSE.'+name, license_text, 0o644
    yield 'SHA256SUMS', ('\n'.join(checks)+'\n').encode(), 0o644
