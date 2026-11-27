#!/usr/bin/env python3
"""Build the fork's noarch GlInjector APK with the pinned native apk v3 writer."""
import argparse
import gzip
import hashlib
import io
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tarfile
import tempfile
from urllib.request import Request, urlopen

HERE = Path(__file__).resolve().parent
ASSETS = HERE.parents[1] / "assets"
EPOCH = 1785328972
NAME = "glinjector-3.0.7-r9.apk"
IPK = "glinjector_3.0.7-8_all.ipk"
TOOLS = "apk-tools-static-3.0.9-r0.apk"
SOURCES = {
    IPK: ("https://github.com/VMatrices/glinjector/releases/download/v3.0.7/" + IPK,
          "67e86e7a0126aaee8bb1077fd52e284bdc8d569eb0193ed89352df58f757d552"),
    TOOLS: ("https://dl-cdn.alpinelinux.org/alpine/v3.23/main/x86_64/" + TOOLS,
            "ea77b2533566e70c9566c03748199b79348010c3199ba02d97e0634cf0fa9ef7"),
}
ARGON = {
    "luci-theme-argon-3.2.0-r1.apk": "1cb04a7f3a6dcf292fe76d3771c911d01013fa4da23ddb550314feb927a86c2e",
    "luci-app-argon-config-3.2.0-r1.apk": "ba71654903fb7a7536dbc0a78ffdda87103e3ab13e4df76484602fd9fbc9dd3d",
    "luci-i18n-argon-config-zh-cn-3.2.0-r1.apk": "0608e642671e7001506b148f8ee903618aa0bb815c70874900641d9015fb0c72",
}
PAYLOAD = {
    "etc/config/glinjector", "etc/glinjector/core.js", "lib/upgrade/keep.d/glinjector",
    "usr/share/gl-upload.d/glinjector", "usr/share/gl-validator.d/glinjector.lua",
    "usr/share/oui/menu.d/glinjector.json", "www/upload/bg_example.jpg",
    "www/views/gl-sdk4-ui-glinjector.common.js.gz",
    *("www/i18n/gl-sdk4-ui-glinjector." + lang + ".json" for lang in ("en", "ja", "zh-cn", "zh-tw")),
}


def checked(data, expect, label):
    if hashlib.sha256(data).hexdigest() != expect:
        raise ValueError("SHA-256 mismatch: " + label)
    return data


def source(name, directory):
    url, digest = SOURCES[name]
    if directory:
        data = (directory / name).read_bytes()
    else:
        req = Request(url, headers={"User-Agent": "glinjector-apk-builder/1"})
        with urlopen(req, timeout=90) as response:
            data = response.read(16 * 1024 * 1024)
    return checked(data, digest, name)


def fixed_core(data):
    text = data.decode()
    changes = [
        ('x=e=>fetch(w+"?luci_username="+encodeURIComponent(b.vm.form.username)+"&luci_password="+encodeURIComponent(b.vm.form.password)).then(i=>e&&e(i))',
         'nativeLuci=path=>{let target=new URL(path,location.origin);target.port=target.protocol==="https:"?"8443":"8080";return target.href},x=()=>location.assign(nativeLuci("/cgi-bin/luci/"))'),
        ('let i=e.login;e.login=n=>{i.call(e,n),x()},b={vm:e,method:e.login}', 'b={vm:e}'),
        ('o.onclick=l=>{setTimeout(g=>n.login=e.glLogin.method,1e3),n.login=g=>x(r=>{n.isLoading=!1,r.status==200?location.href=w+"/":(n.$message.closeAll(),n.$message.error(n.$t("login.err_msg")))}),n.handleLogin()}',
         'o.onclick=l=>{l.preventDefault();x()}'),
        ('{name:"Auto refresh LuCI cookies",condition:()=>!location.hash.match("login"),delayCondition:()=>document.querySelector(".home-wrapper"),complete:()=>_,process(){_=setInterval(()=>fetch(w+"/"),1e5)}},', ''),
        ('r.innerHTML=g,document.body.append(r)', 'r.textContent=g,document.body.append(r)'),
        ('let s=l(r.link,r.icon);e.switchElm.prepend(s)',
         'let native=r.link==="/cgi-bin/luci"||r.link.startsWith("/cgi-bin/luci/"),s=l(native?nativeLuci(r.link):r.link,r.icon);if(native){s.target="_blank";s.rel="noopener noreferrer";e.switchElm.prepend(s);h.bind(s,r.name);continue}e.switchElm.prepend(s)'),
        ('n.onload=()=>f("",\'[href="/cgi-bin/luci/admin/logout"]{display:none !important}\',n.contentDocument),n.onload(),',
         ''),
        ('d.href=r,d.innerHTML=\'<span class="gli-btn-icon \'+s+\'">\',d',
         'd.href=r;let icon=document.createElement("span");icon.className="gli-btn-icon "+s;d.appendChild(icon);return d'),
    ]
    # The original function returns a comma expression. A statement block is used above.
    old, new = changes[-1]
    changes[-1] = ('return d.classList.add("gli-navbtn","gli-additional"),' + old,
                   'd.classList.add("gli-navbtn","gli-additional");' + new)
    for before, after in changes:
        if text.count(before) != 1:
            raise RuntimeError("Unexpected upstream UI template")
        text = text.replace(before, after)
    if "luci_password" in text or "form.password" in text or text.count("GL_UI_CONFIG") != 1:
        raise RuntimeError("UI verification failed")
    return text.encode()


def fixed_view(data):
    text = gzip.decompress(data).decode()
    changes = [
        ("on:{click:function(n){t.uploadDialog=!0}}", 'on:{click:async function(){try{let slot=await t.rpc("prepare_upload",{prefix:t.imgPrefix});t.uploadPath=slot.path;t.uploadId=slot.id;t.uploadDialog=!0}catch(err){t.$message.error("Cannot prepare image upload")}}}'),
        ('path:"/tmp/glinjector_upload"', "path:t.uploadPath"),
        ("wallpapers:Lt,uploadDialog:!1", 'wallpapers:Lt,uploadDialog:!1,uploadPath:"",uploadId:""'),
        ('this.rpc("upload_image",{prefix:this.imgPrefix,ext:t.replace(/^.+?\\./,"")})',
         'this.rpc("upload_image",{prefix:this.imgPrefix,id:this.uploadId})'),
    ]
    for before, after in changes:
        if text.count(before) != 1:
            raise RuntimeError("Unexpected upstream upload view")
        text = text.replace(before, after)
    output = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=output, mtime=0) as compressed:
        compressed.write(text.encode())
    return output.getvalue()


def prepare(root, inputs):
    with tarfile.open(fileobj=io.BytesIO(source(IPK, inputs))) as outer:
        with tarfile.open(fileobj=outer.extractfile("./data.tar.gz")) as inner:
            for name in sorted(PAYLOAD):
                member = inner.getmember("./" + name)
                if not member.isfile():
                    raise RuntimeError("Unexpected file type: " + name)
                data = inner.extractfile(member).read()
                if name == "etc/glinjector/core.js":
                    data = fixed_core(data)
                elif name == "www/views/gl-sdk4-ui-glinjector.common.js.gz":
                    data = fixed_view(data)
                elif name == "usr/share/gl-upload.d/glinjector":
                    data = b"".join(
                        ("/var/run/glinjector_" + slot + "_%d+_%d+%.upload$\n").encode()
                        for slot in ("bg_login", "bg_home"))
                elif name == "lib/upgrade/keep.d/glinjector":
                    data = b"".join(
                        ("/www/upload/glinjector-" + slot + "." + ext + "\n").encode()
                        for slot in ("bg_login", "bg_home") for ext in ("jpg", "png", "gif"))
                target = root / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(data)
    rpc = root / "usr/lib/oui-httpd/rpc/glinjector"
    rpc.parent.mkdir(parents=True)
    rpc.write_bytes((HERE / "rpc.lua").read_bytes().replace(b"\r\n", b"\n"))
    license_path = root / "usr/share/licenses/glinjector/LICENSE"
    license_path.parent.mkdir(parents=True)
    shutil.copyfile(HERE.parent / "LICENSE.glinjector", license_path)
    for path in [root, *root.rglob("*")]:
        path.chmod(0o755 if path.is_dir() else 0o644)
        os.utime(path, (EPOCH, EPOCH))


def unpack_tool(inputs, destination):
    raw = gzip.decompress(source(TOOLS, inputs))
    with tarfile.open(fileobj=io.BytesIO(raw), mode="r:", ignore_zeros=True) as tar:
        tool = tar.extractfile("sbin/apk.static").read()
    destination.write_bytes(tool)
    destination.chmod(0o755)


def build(apk, root, out, hook):
    args = ["mkpkg", "--files", str(root), "--output", str(out)]
    for item in ("name:glinjector", "version:3.0.7-r9", "arch:noarch", "license:GPL-3.0-only",
                 "description:GL web UI customization with a locally hardened RPC",
                 "url:https://github.com/VMatrices/glinjector", "depends:libuci-lua lua-cjson luci-lib-nixio",
                 "build-time:" + str(EPOCH)):
        args.extend(["--info", item])
    args.extend(["--script", "pre-deinstall:" + str(hook)])
    subprocess.run([str(apk), *args], check=True, env=dict(os.environ, SOURCE_DATE_EPOCH=str(EPOCH)))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--inputs", type=Path, help="Use already downloaded, hash-checked sources from this folder")
    parser.add_argument("--assets", type=Path, default=ASSETS, help="Folder with the three pinned Argon packages")
    parser.add_argument("--prepare-only", type=Path, help="Create an empty staging tree without running Linux binaries")
    args = parser.parse_args()
    for name, digest in ARGON.items():
        checked((args.assets / name).read_bytes(), digest, name)
    if args.prepare_only:
        args.prepare_only.mkdir(parents=True, exist_ok=False)
        prepare(args.prepare_only, args.inputs)
        return
    if platform.system() != "Linux" or platform.machine() != "x86_64" or os.geteuid() != 0:
        raise SystemExit("Use a Linux x86_64 root-owned build container or runner.")
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        root = folder / "root"
        root.mkdir()
        prepare(root, args.inputs)
        apk = folder / "apk.static"
        unpack_tool(args.inputs, apk)
        hook = folder / "pre-deinstall"
        hook.write_bytes((HERE / "pre-deinstall.sh").read_bytes().replace(b"\r\n", b"\n"))
        hook.chmod(0o755)
        output = folder / NAME
        build(apk, root, output, hook)
        repeat = folder / "repeat.apk"
        build(apk, root, repeat, hook)
        if repeat.read_bytes() != output.read_bytes():
            raise RuntimeError("Builds differ")
        packages = [output, *(args.assets / name for name in ARGON)]
        for package in packages:
            subprocess.run([str(apk), "--allow-untrusted", "verify", str(package)], check=True)
        shutil.copyfile(output, args.assets / NAME)
        sums = dict(ARGON, **{NAME: hashlib.sha256(output.read_bytes()).hexdigest()})
        manifest = "".join(f"{sums[name]}  {name}\n" for name in sorted(sums))
        (args.assets / "SHA256SUMS").write_bytes(manifest.encode("ascii"))
        print(manifest, end="")


if __name__ == "__main__":
    main()
