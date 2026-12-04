#!/usr/bin/env python3
"""Build the original GlInjector login with a separately checked wallpaper upload."""

import argparse
import os
import platform
import shutil
import subprocess
import tempfile
from pathlib import Path

from upstream import ASSETS, EPOCH, NAME, digest, protected_entries, read_ipk, unpack_tool
from verify import verify_package


def stage(entries, root):
    for name, member, content in entries:
        target = root / name
        if content is None:
            target.mkdir(parents=True, exist_ok=True)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(content)
        os.chown(target, member.uid, member.gid)
        target.chmod(member.mode)
    # Child creation changes directory mtimes. Set all timestamps last.
    for name, member, _ in reversed(entries):
        os.utime(root / name, (member.mtime, member.mtime))


def build(apk, root, out, hooks):
    cmd = [apk, "mkpkg", "--files", root, "--output", out]
    for value in ("name:glinjector", "version:3.0.7-r11", "arch:noarch",
                  "license:GPL-3.0-only", "depends:libc libuci-lua luci-lib-nixio lua-cjson",
                  "description:GlInjector with original login and isolated wallpaper uploads",
                  "url:https://github.com/VMatrices/glinjector", f"build-time:{EPOCH}"):
        cmd.extend(["--info", value])
    for kind, path in hooks.items():
        cmd.extend(["--script", f"{kind}:{path}"])
    subprocess.run(cmd, check=True, env=dict(os.environ, SOURCE_DATE_EPOCH=str(EPOCH)))


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--inputs", type=Path, help="Directory containing both pinned source packages")
    args.add_argument("--output", type=Path, default=ASSETS / NAME)
    opt = args.parse_args()
    if platform.system() != "Linux" or platform.machine() != "x86_64" or os.geteuid() != 0:
        args.error("Run on a root-owned, disposable Linux x86_64 runner")
    author, scripts = read_ipk(opt.inputs)
    entries = protected_entries(author)
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        apk = folder / "apk.static"
        unpack_tool(opt.inputs, apk)
        stage(entries, folder / "root")
        hooks = {}
        for kind, content in scripts.items():
            path = folder / kind
            path.write_bytes(content)
            hooks[kind] = path
        output = folder / NAME
        build(apk, folder / "root", output, hooks)
        repeat = folder / "repeat.apk"
        build(apk, folder / "root", repeat, hooks)
        if repeat.read_bytes() != output.read_bytes():
            raise RuntimeError("APK rebuild is not deterministic")
        verify_package(apk, output, entries, scripts, folder / "verified")
        opt.output.parent.mkdir(exist_ok=True, parents=True)
        shutil.copyfile(output, opt.output)
        print(f"{digest(output.read_bytes())}  {opt.output.name}")


if __name__ == "__main__":
    main()
