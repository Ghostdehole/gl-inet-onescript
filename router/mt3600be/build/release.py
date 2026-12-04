"""Build a reproducible archive of the files used by the router installer."""
import argparse
from contextlib import contextmanager
import gzip
import hashlib
import io
import os
from pathlib import Path
import runpy
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "assets"
ARCHIVE = "mt3600be-op25-1.4.1.tar.gz"


def add_file(archive, name, data, mode=0o644):
    entry = tarfile.TarInfo("mt3600be/" + name)
    entry.size = len(data)
    entry.mode = mode
    archive.addfile(entry, io.BytesIO(data))


def stage(output):
    checks = (ASSETS / "SHA256SUMS").read_text("ascii").splitlines()
    blobs = {p.name: p.read_bytes() for p in ASSETS.glob("*.apk")}
    expected = {"glinjector-3.0.7-r9.apk", "glinjector-3.0.7-r11.apk",
                "luci-theme-argon-3.2.0-r1.apk", "luci-app-argon-config-3.2.0-r1.apk",
                "luci-i18n-argon-config-zh-cn-3.2.0-r1.apk"}
    if set(blobs) != expected or sorted(checks) != sorted(
        f"{hashlib.sha256(data).hexdigest()}  {name}" for name, data in blobs.items()
    ):
        raise ValueError("APK checksums or asset set do not match")
    path = output / ARCHIVE
    with path.open("wb") as dest, gzip.GzipFile(filename="", fileobj=dest, mode="wb", mtime=0, compresslevel=6) as gz:
        with tarfile.open(fileobj=gz, mode="w", format=tarfile.USTAR_FORMAT) as archive:
            for name, mode in (("install.sh", 0o755), ("README.md", 0o644),
                               ("quickstart-fix/install.sh", 0o755), ("quickstart-fix/curl", 0o755),
                               ("quickstart-menu-fix/install.sh", 0o755),
                               ("quickstart-menu-fix/sidebar.js", 0o644),
                               ("gl-login-fix/https-login.html", 0o644),
                               ("view-cache-fix/install.sh", 0o755), ("view-cache-fix/view.ut", 0o644)):
                add_file(archive, name, (ROOT / name).read_text("utf-8").encode(), mode)
            for directory in ("interfaces-fix", "channel-fix", "firewall-view-fix"):
                for filename in ("install.sh", "patch.awk", "compat.js"):
                    name = directory + "/" + filename
                    add_file(archive, name, (ROOT / name).read_text("utf-8").encode(),
                             0o755 if filename == "install.sh" else 0o644)
            for name, data in sorted(blobs.items()):
                add_file(archive, "assets/" + name, data)
            add_file(archive, "assets/SHA256SUMS", ("\n".join(checks)+"\n").encode())
            for folder in ("gl-login-fix", "glinjector-upstream", "hosts-fix", "personal"):
                extensions = (".sh", ".lua", ".awk", ".js", ".json")
                if folder == "glinjector-upstream":
                    extensions += (".sha256",)
                for src in sorted((ROOT/folder).rglob("*")):
                    if not src.is_file() or "packages" in src.parts or src.suffix not in extensions:
                        continue
                    if src.name.startswith("test-"):
                        continue
                    add_file(archive, src.relative_to(ROOT).as_posix(), src.read_text("utf-8").encode(),
                             0o755 if src.suffix == ".sh" else 0o644)
            payload = runpy.run_path(str(ROOT/"build/payload.py"))
            for name, data, mode in payload["items"]():
                add_file(archive, "personal/packages/" + name, data, mode)
            for name in ("LICENSE.argon","LICENSE.glinjector","LICENSE.geoview","LICENSE.passwall2","THIRD-PARTY.md"):
                add_file(archive, "licenses/"+name, (ROOT/"build"/name).read_text("utf-8").encode())
            for name in ("geoview-feed.adb","passwall.pub","verify-geoview.py"):
                source=ROOT/"build/provenance"/name
                data=source.read_bytes() if name.endswith(".adb") else source.read_text("utf-8").encode()
                add_file(archive, "licenses/provenance/"+name, data)
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    (output/"SHA256SUMS").write_bytes(f"{digest}  {ARCHIVE}\n".encode())
    return digest


@contextmanager
def publish_lock(output):
    # Closing the descriptor also unlocks it after an interrupted build. Keep
    # its inode stable so a concurrent writer cannot open a different lock.
    with (output / ".mt3600be-publish.lock").open("a+b") as handle:
        if os.name == "nt":
            import msvcrt
            handle.seek(0)
            msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield


def build(output):
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".mt3600be-build-", dir=output) as temp:
        staging = Path(temp)
        digest = stage(staging)
        # Stage both files before touching previous output. Serialize writers
        # and recover the small checksum file if the archive rename fails.
        with publish_lock(output):
            sums = output / "SHA256SUMS"
            previous = sums.read_bytes() if sums.exists() else None
            (staging / "SHA256SUMS").replace(sums)
            try:
                (staging / ARCHIVE).replace(output / ARCHIVE)
            except BaseException:
                if previous is None:
                    sums.unlink()
                else:
                    backup = staging / "previous-sums"
                    backup.write_bytes(previous)
                    backup.replace(sums)
                raise
    print(digest, ARCHIVE)
    return output / ARCHIVE


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    build(parser.parse_args().output)
