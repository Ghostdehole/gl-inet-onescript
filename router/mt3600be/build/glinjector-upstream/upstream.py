"""Read the verified author release and its APK packaging tool."""

import hashlib
import io
import sys
import tarfile
from pathlib import Path

# The existing builder owns the hashes, release URLs and pinned apk.static.
# Only the input readers are shared. No fork-specific payload changes are used.
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "glinjector"))
from build import EPOCH, IPK, source, unpack_tool
sys.path.pop(0)

NAME = "glinjector-3.0.7-r10.apk"
ASSETS = Path(__file__).resolve().parents[2] / "assets"
HOOKS = {"post-install": "postinst-pkg", "post-upgrade": "postinst-pkg",
         "pre-deinstall": "prerm-pkg"}


def read_ipk(inputs):
    with tarfile.open(fileobj=io.BytesIO(source(IPK, inputs))) as outer:
        with tarfile.open(fileobj=outer.extractfile("./data.tar.gz")) as payload:
            entries = []
            for member in payload:
                name = member.name.removeprefix("./")
                if (Path(name).is_absolute() or ".." in Path(name).parts
                        or not (member.isfile() or member.isdir())):
                    raise ValueError(f"Unexpected author payload entry: {name}")
                content = payload.extractfile(member).read() if member.isfile() else None
                entries.append((name, member, content))
        with tarfile.open(fileobj=outer.extractfile("./control.tar.gz")) as control:
            scripts = {key: control.extractfile("./" + name).read()
                       for key, name in HOOKS.items()}
            conffiles = control.extractfile("./conffiles").read().splitlines()
    if sum(content is not None for _, _, content in entries) != 14:
        raise ValueError("Unexpected author release file count")
    if set(conffiles) != {b"/etc/config/glinjector", b"/www/upload/bg_example.jpg"}:
        raise ValueError("Unexpected author configuration file declarations")
    return entries, scripts


def digest(data):
    return hashlib.sha256(data).hexdigest()
