#!/usr/bin/env python3
"""Exercise the APK v3 solver and payload installation in a new, isolated root."""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
from build import ARGON, ASSETS, NAME, unpack_tool


def run(*args):
    subprocess.run([str(arg) for arg in args], check=True)


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--inputs", type=Path, help="Optional directory with the pinned Alpine tools package")
parser.add_argument("--assets", type=Path, default=ASSETS)
args = parser.parse_args()
if not hasattr(os, "geteuid") or os.geteuid() != 0:
    raise SystemExit("Run on a disposable Linux x86_64 runner as root.")
assets = args.assets.resolve()
with tempfile.TemporaryDirectory() as temp:
    folder = Path(temp)
    apk = folder / "apk.static"
    unpack_tool(args.inputs, apk)
    root = folder / "root"
    root.mkdir()
    # Model dependency names only. This test does not emulate the vendor ABI.
    dependencies = (
        "ca-bundle", "coreutils", "coreutils-timeout", "flock", "jsonfilter", "libc",
        "luci-base", "ucode-mod-math", "wget-ssl", "libuci-lua", "lua-cjson", "luci-lib-nixio",
    )
    fixtures = []
    for name in dependencies:
        package = folder / (name + "-1-r0.apk")
        run(apk, "mkpkg", "--info", "name:" + name, "--info", "version:1-r0", "--info",
            "arch:noarch", "--info", "description:isolated dependency fixture", "--output", package)
        fixtures.append(package)
    packages = [assets / name for name in (*ARGON.keys(), NAME)]
    base = (apk, "--root", root, "--allow-untrusted", "--no-network", "--no-scripts")
    run(*base, "--initdb", "add", *fixtures, *packages)
    run(*base, "info", "--installed", "glinjector", "luci-theme-argon", "luci-app-argon-config",
        "luci-i18n-argon-config-zh-cn")
    actual = (root / "usr/lib/oui-httpd/rpc/glinjector").read_bytes()
    source = Path(__file__).with_name("rpc.lua").read_bytes().replace(b"\r\n", b"\n")
    if hashlib.sha256(actual).digest() != hashlib.sha256(source).digest():
        raise RuntimeError("Installed RPC differs from source")
    if not (root / "www/luci-static/argon").is_dir():
        raise RuntimeError("Missing installed LuCI theme directory")
    if (root / "etc/nginx/gl-conf.d/luci-fixed.conf").exists():
        raise RuntimeError("An unexpected nginx override was installed")
    print("All four real APKs installed into a blank root with synthetic dependencies and scripts disabled.")
