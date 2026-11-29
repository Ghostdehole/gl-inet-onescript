"""Build a reproducible archive of the files used by the router installer."""
import argparse
import gzip
import hashlib
import io
from pathlib import Path
import tarfile

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "assets"
ARCHIVE = "mt3600be-op25-1.2.2.tar.gz"


def add_file(archive, name, data, mode=0o644):
    entry = tarfile.TarInfo("mt3600be/" + name)
    entry.size = len(data)
    entry.mode = mode
    archive.addfile(entry, io.BytesIO(data))


def build(output):
    checks = (ASSETS / "SHA256SUMS").read_text("ascii").splitlines()
    blobs = {p.name: p.read_bytes() for p in ASSETS.glob("*.apk")}
    if len(blobs) != 4 or sorted(checks) != sorted(
        f"{hashlib.sha256(data).hexdigest()}  {name}" for name, data in blobs.items()
    ):
        raise ValueError("APK checksums or asset set do not match")
    output.mkdir(parents=True, exist_ok=True)
    path = output / ARCHIVE
    with path.open("wb") as dest, gzip.GzipFile(filename="", fileobj=dest, mode="wb", mtime=0, compresslevel=9) as gz:
        with tarfile.open(fileobj=gz, mode="w", format=tarfile.USTAR_FORMAT) as archive:
            for name, mode in (("install.sh", 0o755), ("README.md", 0o644),
                               ("quickstart-fix/install.sh", 0o755), ("quickstart-fix/curl", 0o755),
                               ("quickstart-menu-fix/install.sh", 0o755),
                               ("quickstart-menu-fix/sidebar.js", 0o644),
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
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    (output/"SHA256SUMS").write_bytes(f"{digest}  {ARCHIVE}\n".encode())
    print(digest, ARCHIVE)
    return path


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    build(parser.parse_args().output)
