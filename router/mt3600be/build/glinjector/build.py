#!/usr/bin/env python3
"""Check the vendored Argon packages and share the pinned GlInjector build inputs."""
import argparse
import gzip
import hashlib
import io
from pathlib import Path
import tarfile
from urllib.request import Request, urlopen

HERE = Path(__file__).resolve().parent
ASSETS = HERE.parents[1] / "assets"
EPOCH = 1785328972
IPK = "glinjector_3.0.7-8_all.ipk"
TOOLS = "apk-tools-static-3.0.9-r0.apk"
SOURCES = {
    IPK: ("https://github.com/VMatrices/glinjector/releases/download/v3.0.7/" + IPK,
          "67e86e7a0126aaee8bb1077fd52e284bdc8d569eb0193ed89352df58f757d552"),
    TOOLS: ("https://mirror.latigo.net/alpine/v3.23/main/x86_64/" + TOOLS,
            "ea77b2533566e70c9566c03748199b79348010c3199ba02d97e0634cf0fa9ef7"),
}
ARGON = {
    "luci-theme-argon-3.2.0-r1.apk": "1cb04a7f3a6dcf292fe76d3771c911d01013fa4da23ddb550314feb927a86c2e",
    "luci-app-argon-config-3.2.0-r1.apk": "ba71654903fb7a7536dbc0a78ffdda87103e3ab13e4df76484602fd9fbc9dd3d",
    "luci-i18n-argon-config-zh-cn-3.2.0-r1.apk": "0608e642671e7001506b148f8ee903618aa0bb815c70874900641d9015fb0c72",
}


def checked(data, expect, label):
    if hashlib.sha256(data).hexdigest() != expect:
        raise ValueError("SHA-256 mismatch: " + label)
    return data


def source(name, directory):
    url, digest = SOURCES[name]
    if directory:
        data = (directory / name).read_bytes()
    elif name == TOOLS:
        # Alpine's rolling package indexes can prune a fixed build revision.
        data = (HERE / TOOLS).read_bytes()
    else:
        req = Request(url, headers={"User-Agent": "glinjector-apk-builder/1"})
        with urlopen(req, timeout=90) as response:
            data = response.read(16 * 1024 * 1024)
    return checked(data, digest, name)


def unpack_tool(inputs, destination):
    raw = gzip.decompress(source(TOOLS, inputs))
    with tarfile.open(fileobj=io.BytesIO(raw), mode="r:", ignore_zeros=True) as tar:
        tool = tar.extractfile("sbin/apk.static").read()
    destination.write_bytes(tool)
    destination.chmod(0o755)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--assets", type=Path, default=ASSETS)
    assets = parser.parse_args().assets
    for name, digest in ARGON.items():
        checked((assets / name).read_bytes(), digest, name)
        print(f"{digest}  {name}")
