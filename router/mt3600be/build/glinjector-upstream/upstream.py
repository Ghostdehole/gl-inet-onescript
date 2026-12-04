"""Read the verified author release and its APK packaging tool."""

import hashlib
import gzip
import copy
import io
import sys
import tarfile
from pathlib import Path

# The existing builder owns the hashes, release URLs and pinned apk.static.
# Only the input readers are shared. No fork-specific payload changes are used.
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "glinjector"))
from build import EPOCH, IPK, source, unpack_tool
sys.path.pop(0)

NAME = "glinjector-3.0.7-r11.apk"
HERE = Path(__file__).resolve().parent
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


RPC = "usr/lib/oui-httpd/rpc/glinjector"
VIEW = "www/views/gl-sdk4-ui-glinjector.common.js.gz"
ALLOWED = "usr/share/gl-upload.d/glinjector"
VALIDATOR = "usr/share/gl-validator.d/glinjector.lua"
HELPERS = "usr/libexec/glinjector"
SLOT_PATTERNS = b"".join(b"/var/run/glinjector_" + slot + b"_" + b"[0-9a-f]" * 32 + b"%.upload$\n"
                         for slot in (b"bg_login", b"bg_home"))


def protected_view(data):
    text = gzip.decompress(data).decode()
    changes = (
        ('on:{click:function(n){t.uploadDialog=!0}}',
         'on:{click:async function(){try{const s=await t.rpc("prepare_upload",{prefix:t.imgPrefix});'
         't.uploadPath=s.path;t.uploadId=s.id;t.uploadDialog=!0}catch(err){t.$message.error("Cannot prepare image upload")}}}'),
        ('path:"/tmp/glinjector_upload"', 'path:t.uploadPath'),
        ('wallpapers:Lt,uploadDialog:!1', 'wallpapers:Lt,uploadDialog:!1,uploadPath:"",uploadId:""'),
        ('this.rpc("upload_image",{prefix:this.imgPrefix,ext:',
         'this.rpc("upload_image",{prefix:this.imgPrefix,id:this.uploadId,ext:'),
    )
    for before, after in changes:
        if text.count(before) != 1:
            raise ValueError("Unexpected upstream upload transport")
        text = text.replace(before, after)
    result = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=result, mtime=0) as gz:
        gz.write(text.encode())
    return result.getvalue()


def protected_entries(author):
    """Keep the login core and public UI; replace the upload transport and its receiver."""
    output = []
    private_settings = None
    for path, member, content in author:
        if path == RPC:
            marker = b"    upload_image = function(param)"
            if content.count(marker) != 1:
                raise ValueError("Unexpected upstream RPC layout")
            private_settings = content[:content.index(marker)] + b"}\n"
            content = (HERE / "rpc.lua").read_bytes().replace(b"\r\n", b"\n")
        elif path == VIEW:
            content = protected_view(content)
        elif path == ALLOWED:
            content = SLOT_PATTERNS
            # GL's nginx worker reads the allowlist as nobody. Entries are
            # root-owned public path patterns, containing no upload tokens.
            member = copy.copy(member)
            member.mode = 0o644
        elif path == VALIDATOR:
            content = (HERE / "validator.lua").read_bytes().replace(b"\r\n", b"\n")
        output.append((path, member, content))
    if not private_settings:
        raise ValueError("Missing upstream settings methods")
    for path, mode, content in (
        ("usr/libexec", 0o755, None),
        (HELPERS, 0o755, None),
        (HELPERS + "/upstream.lua", 0o644, private_settings),
        (HELPERS + "/upload.lua", 0o644, (HERE / "upload.lua").read_bytes().replace(b"\r\n", b"\n")),
    ):
        member = tarfile.TarInfo(path)
        member.mode, member.mtime = mode, EPOCH
        member.type = tarfile.DIRTYPE if content is None else tarfile.REGTYPE
        output.append((path, member, content))
    return output
