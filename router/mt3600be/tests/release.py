"""Exercise the router download entry point against the reproducible archive."""
import os
from pathlib import Path
import runpy
import subprocess
import tempfile


component = Path(__file__).resolve().parents[1]
repository = component.parents[1]
release = runpy.run_path(str(component/"build/release.py"))
bash = r"C:\Program Files\Git\bin\bash.exe" if os.name == "nt" else "/bin/bash"
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    release["build"](root)
    compiled = (repository/"main.sh").read_text("utf-8")
    digest = (root/"SHA256SUMS").read_text().split()[0]
    assert f"archive_sha={digest}\n" in compiled, "Downloader hash differs from the archive"
    for name in ["/etc/openwrt_release", "/proc/gl-hw-info/model", "/tmp/sysinfo/board_name",
                 "/tmp/sysinfo/model", "/tmp/gl-onescript."]:
        compiled = compiled.replace(name,"./fixture"+name)
    model = root/"fixture/tmp/sysinfo/board_name"
    model.parent.mkdir(parents=True)
    model.write_bytes(b"glinet,gl-mt3600be\n")
    version = root/"fixture/etc/openwrt_release"
    version.parent.mkdir()
    version.write_bytes(b"DISTRIB_RELEASE='25.12-SNAPSHOT'\n")
    (root/"bootstrap").write_bytes(compiled.encode())
    tools = root/"bin"
    tools.mkdir()
    fetch = tools/"curl"
    fetch.write_bytes(b'#!/bin/sh\nfor last do :; done\ncp "$FIXTURE/$ARCHIVE" "$last"\n')
    fetch.chmod(0o755)
    dispatch = tools/"sh"
    dispatch.write_bytes(b'#!/bin/sh\ntest -f "$1" && test "$2" = check || exit 5\nprintf "%s\\n" "$2" > "$FIXTURE/called"\n')
    dispatch.chmod(0o755)
    def test(ok, option="check"):
        marker = root/"called"
        marker.unlink(missing_ok=True)
        result = subprocess.run([bash, "-c", 'export FIXTURE="$PWD" PATH="$PWD/bin:/usr/bin:/bin"; /bin/sh ./bootstrap "$1"', "_", option],
                                cwd=root, env=dict(os.environ,ARCHIVE=release["ARCHIVE"]), capture_output=True)
        assert (result.returncode==0)==ok and marker.exists()==ok,(result.stdout,result.stderr)
        assert not list((root/"fixture/tmp").glob("gl-onescript.*"))
    test(True)
    test(False,"legacy")
    with (root/release["ARCHIVE"]).open("ab") as archive:
        archive.write(b"corrupt")
    test(False)
    model.write_bytes(b"glinet,other\n")
    test(False)
    print("PASS: portable bootstrap, fixed archive digest, altered archive rejection and model detection")
