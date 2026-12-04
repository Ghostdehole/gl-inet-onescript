#!/usr/bin/env python3
"""Compare the resulting package with the author's pinned original release."""

import argparse
import os
import stat
import subprocess
import tempfile
import zlib
from pathlib import Path

from upstream import ASSETS, NAME, digest, protected_entries, read_ipk, unpack_tool


def verify_package(apk, package, entries, scripts, root):
    root.mkdir()
    subprocess.run([apk, "--allow-untrusted", "verify", package], check=True)
    subprocess.run([apk, "--allow-untrusted", "extract", "--destination", root, package], check=True)
    paths = {p.relative_to(root).as_posix() for p in root.rglob("*")}
    if paths != {name for name, _, _ in entries if name != "."}:
        raise RuntimeError("APK payload paths differ from the author archive")
    for name, member, expected in entries:
        path = root / name
        if name == ".":  # APK extract uses the caller's destination directory.
            continue
        info = path.lstat()
        if (stat.S_IMODE(info.st_mode), info.st_uid, info.st_gid) != (member.mode, member.uid, member.gid):
            raise RuntimeError(f"APK permissions or ownership differ: {name}")
        if expected is not None:
            if not stat.S_ISREG(info.st_mode) or path.read_bytes() != expected:
                raise RuntimeError(f"APK data differs: {name}")
            print(f"{digest(expected)}  {name}")
        elif not stat.S_ISDIR(info.st_mode):
            raise RuntimeError(f"Expected directory: {name}")
    # Read back APK's named lifecycle script fields via the package database.
    # No author scripts are executed during integrity verification.
    raw = package.read_bytes()
    if raw.startswith(b"ADBd"):
        raw = zlib.decompress(raw[4:], -zlib.MAX_WBITS)
    if not raw.startswith(b"ADB."):
        raise RuntimeError("Expected a native APK v3 database")
    for kind, content in scripts.items():
        if content not in raw:
            raise RuntimeError(f"Missing original lifecycle script data: {kind}")
    dump = subprocess.check_output([apk, "adbdump", package], text=True)
    for kind in scripts:
        if not any(line.lstrip().startswith(kind + ":") for line in dump.splitlines()):
            raise RuntimeError(f"Missing native lifecycle phase: {kind}")
    print("Verified all 16 package files, original login core, upload guard, modes, owners and native lifecycle phases.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--inputs", type=Path)
    parser.add_argument("--package", type=Path, default=ASSETS / NAME)
    opt = parser.parse_args()
    if not hasattr(os, "geteuid") or os.geteuid() != 0:
        parser.error("Use a disposable Linux x86_64 runner as root")
    entries, scripts = read_ipk(opt.inputs)
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        apk = folder / "apk.static"
        unpack_tool(opt.inputs, apk)
        verify_package(apk, opt.package.resolve(), protected_entries(entries), scripts, folder / "verified")
