"""Exercise interrupted core installation, offline rebuilds and documented launchers in disposable directories."""
import hashlib
import os
from pathlib import Path
import re
import runpy
import subprocess
import tempfile
from unittest.mock import patch

component = Path(__file__).resolve().parents[1]
bash = r"C:\Program Files\Git\bin\bash.exe" if os.name == "nt" else "/bin/bash"
sha = lambda content: hashlib.sha256(content).hexdigest()


def test_core(folder):
    def write(name, text):
        file = folder / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, "utf-8", newline="\n")
        file.chmod(0o755)

    packages = {"geoview": "0.2.9-r1", "luci-app-passwall2": "26.12.1-r1",
                "luci-i18n-passwall2-zh-cn": "26.12.1"}
    names = [f"{n}-{v}.apk" for n, v in packages.items()]
    for name in names:
        write("personal/packages/" + name, "fixture " + name)
    bundled = "#!/bin/sh\necho 'sing-box version 1.14.11'\n# release\n"
    dependency = bundled.replace("# release", "# feed")
    write("dependency", dependency)
    write("personal/packages/sing-box", bundled)
    write("personal/packages/xray", "#!/bin/sh\necho 'Xray 26.11.9'\n")
    checks = [sha((folder / "personal/packages" / name).read_bytes()) + "  " + name
              for name in [*names, "sing-box", "xray"]]
    write("personal/packages/SHA256SUMS", "\n".join(checks) + "\n")
    write("fs/etc/apk/repositories.d/distfeeds.list", "local\n")
    for path in ("fs/etc/apk/keys", "fs/etc/config", "fs/usr/bin", "work"):
        (folder / path).mkdir(parents=True, exist_ok=True)
    source = (component / "install.sh").read_text("utf-8")
    funcs = "\n".join(re.search(r"^" + name + r"\(\) \{.*?^\}", source, re.M | re.S)[0]
                      for name in ("check_feed_file", "add_feed_file", "install_passwall"))
    def relocate(text):
        return re.sub(r"/(?:usr/bin|usr/libexec|etc)/", lambda m: "./fs" + m[0], text)
    write("personal/pinned-packages.sh", relocate((component / "personal/pinned-packages.sh").read_text("utf-8")))
    write("run", """#!/bin/sh
set -eu
base=.;work=./work;stock_feeds=./fs/etc/apk/repositories.d/distfeeds.list
die() { echo "$*" >&2; exit 1; }
prepare_tagged_world() { :; }
apk() {
    case "$1" in
        info) test -f installed || return 1; case "$*" in *'>'*) return 1;; esac ;;
        manifest) printf 'sha256-160:%.40s  usr/bin/sing-box\\n' "$(sha256sum dependency)" ;;
        version)
            case "$3:$4" in
                1.14.7:1.14.11|1.14.9:1.14.11) echo '<' ;;
                *) echo '>' ;;
            esac ;;
        *) return 1 ;;
    esac
}
uci() {
    if [ -f custom ] && [ "$3" = 'passwall2.@global_app[0].sing_box_file' ]; then cat custom; else return 1; fi
}
passwall_apk() {
    if [ "$1" = add ] && [ "$2" != --simulate ]; then cp dependency ./fs/usr/bin/sing-box; chmod 755 ./fs/usr/bin/sing-box; fi
}
local_apk() {
    if [ "$2" != --simulate ]; then touch installed; fi
}
mv() {
    if [ -f fail-xray ] && [ "$3" = './fs/usr/bin/xray' ]; then return 1; fi
    command mv "$@"
}
""" + relocate(funcs) + "\ninstall_passwall\n")
    run = lambda: subprocess.run([bash, "./run"], cwd=folder, capture_output=True)
    def run_ok():
        result = run()
        assert result.returncode == 0, result.stderr
        return result.stdout
    failure = folder / "fail-xray"
    pending = folder / "fs/etc/apk/.mt3600be-new-sing-box"
    installed = folder / "fs/usr/bin/sing-box"
    failure.touch()
    assert run().returncode != 0 and pending.is_dir()
    assert installed.read_bytes() == dependency.encode()
    failure.unlink()
    run_ok()
    assert installed.read_bytes() == bundled.encode() and not pending.exists()
    # A changed executable between attempts is independently owned.
    pending.mkdir()
    custom_build = bundled.replace("# release", "# manually replaced")
    write("fs/usr/bin/sing-box", custom_build)
    run_ok()
    assert installed.read_bytes() == custom_build.encode() and not pending.exists()
    # An ordinary reinstall must also retain a same-version custom build.
    run_ok()
    assert installed.read_bytes() == custom_build.encode() and not pending.exists()
    # A configured executable in RAM can disappear at reboot.
    write("custom", "./missing-ram-core\n")
    result = run()
    assert result.returncode != 0 and b"missing-ram-core" in result.stderr
    assert (folder / "custom").read_text().strip() == "./missing-ram-core"
    write("missing-ram-core", custom_build)
    run_ok()
    assert (folder / "missing-ram-core").read_bytes() == custom_build.encode()
    assert installed.read_bytes() == custom_build.encode()

    # A direct installation upgrades older cores but retains newer builds.
    write("custom", "./fs/usr/bin/sing-box\n")
    write("fs/usr/bin/sing-box", bundled.replace("1.14.11", "1.14.9"))
    run_ok()
    assert installed.read_bytes() == bundled.encode()
    newer = custom_build.replace("1.14.11", "1.14.12")
    write("fs/usr/bin/sing-box", newer)
    run_ok()
    assert installed.read_bytes() == newer.encode()

    # Both managed layouts need their adapter upgraded before a separate core swap.
    for layout, version in (("engine", "1.14.9"), ("v2", "1.14.7")):
        launcher = f"./fs/usr/libexec/routing-rules/{layout}/launch.sh"
        entry = "#!/bin/sh\nexit 42\n"
        old_core = bundled.replace("1.14.11", version)
        write(launcher, entry)
        write("custom", launcher + "\n")
        write("fs/etc/mt3600be-routing/files", f"{sha(entry.encode())} {launcher}\n")
        write("fs/usr/bin/sing-box", old_core)
        output = run_ok()
        assert output.index(b"routing-enhance") < output.index(b"sing-box-update")
        assert installed.read_bytes() == old_core.encode()
        assert (folder / launcher).read_bytes() == entry.encode()
        assert (folder / "custom").read_text().strip() == launcher

    # A stale first-install marker must not override the active adapter.
    pending.mkdir()
    write("fs/usr/bin/sing-box", dependency)
    assert b"sing-box-update" in run_ok()
    assert installed.read_bytes() == dependency.encode() and not pending.exists()

    # A recognized launcher cannot be repaired by silently installing an untested core.
    installed.unlink()
    result = run()
    assert result.returncode != 0 and b"usr/bin/sing-box" in result.stderr and not installed.exists()
    write("fs/usr/bin/sing-box", bundled)
    assert b"sing-box-update" not in run_ok()
    # A changed launcher follows custom-path policy, without a managed-upgrade prompt.
    write(launcher, entry + "# custom\n")
    write("fs/usr/bin/sing-box", old_core)
    assert b"sing-box-update" not in run_ok()
    assert installed.read_bytes() == old_core.encode()


def test_offline_build(folder):
    release = runpy.run_path(str(component / "build/release.py"))
    output = folder / "release"
    output.mkdir()
    archive = output / release["ARCHIVE"]
    archive.write_bytes(b"previous accepted archive")
    sums = output / "SHA256SUMS"
    sums.write_text(sha(archive.read_bytes()) + "  " + archive.name + "\n", "utf-8")
    previous = {p.name: p.read_bytes() for p in output.iterdir()}
    with patch.dict(os.environ, MT3600BE_ASSET_CACHE=str(folder / "offline-cache")), \
         patch("urllib.request.urlretrieve", side_effect=OSError("offline")):
        try:
            release["build"](output)
        except OSError as exc:
            assert str(exc) == "offline"
        else:
            raise AssertionError("A clean cache and offline upstream should fail")
    assert {p.name: p.read_bytes() for p in output.iterdir()} == previous
    # Failure of the final rename must also roll the staged checksum back.
    def fake_stage(staging):
        (staging / archive.name).write_bytes(b"candidate archive")
        (staging / sums.name).write_bytes(b"candidate checksums")
        return "candidate"
    replace = Path.replace
    def deny_final_archive(source, target):
        if target == archive:
            raise PermissionError("archive in use")
        return replace(source, target)
    with patch.dict(release["build"].__globals__, stage=fake_stage), patch.object(Path, "replace", deny_final_archive):
        try:
            release["build"](output)
        except PermissionError as exc:
            assert str(exc) == "archive in use"
        else:
            raise AssertionError("Expected final rename failure")
    assert all((output / name).read_bytes() == data for name, data in previous.items())
    with patch.dict(release["build"].__globals__, stage=fake_stage):
        release["build"](output)
    assert archive.read_bytes() == b"candidate archive" and sums.read_bytes() == b"candidate checksums"


def test_readme(folder):
    readme = (component.parents[1] / "README.md").read_text("utf-8")
    commands = [line for line in readme.splitlines() if "curl " in line and "/wkdaily/gl/raw/" in line]
    assert commands
    for line in commands:
        for stub, success in [("return 7", False), ("return 0", False), ("echo 'touch called'", True)]:
            result = subprocess.run([bash, "-c", "curl() { " + stub + "; }\n" + line], cwd=folder)
            assert (result.returncode == 0) == success
            assert (folder / "called").exists() == success
            (folder / "called").unlink(missing_ok=True)


with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)
    test_core(folder)
    test_offline_build(folder)
    test_readme(folder)
print("PASS interrupted core install, direct and managed upgrades, custom core retention, missing cores, offline rebuild and launcher errors")
