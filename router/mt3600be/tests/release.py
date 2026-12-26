"""Exercise the router download entry point against the reproducible archive."""
import os
from pathlib import Path
import re
import runpy
import subprocess
import tarfile
import tempfile


component = Path(__file__).resolve().parents[1]
repository = component.parents[1]
release = runpy.run_path(str(component/"build/release.py"))
bash = r"C:\Program Files\Git\bin\bash.exe" if os.name == "nt" else "/bin/bash"
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    archive = release["build"](root)
    assert archive.read_bytes() == release["build"](root/"repeat").read_bytes(), "Archive is not reproducible"
    with tarfile.open(archive, "r:gz") as bundle:
        members = bundle.getnames()
        assert not any('/v2/' in n or '/v1/' in n for n in members)
        assert 'mt3600be/personal/rules/migrate-layout.sh' in members
        injectors = [n for n in members if n.endswith(".apk") and "/glinjector-" in n]
        assert injectors == ["mt3600be/assets/glinjector-3.0.7-r11.apk"], injectors
        for name in ("personal/core-update.sh", "personal/rules/engine/core-slot.sh",
                     "personal/rules/engine/launch.sh", "personal/rules/engine/launch-core.sh",
                     "personal/rules/engine/entry-guard.sh", "personal/rules/engine/rpc.lua", "personal/rules/luci/overview.js",
                     "personal/rules/engine/settings.lua", "personal/rules/engine/options.lua",
                     "view-cache-fix/install.sh", "view-cache-fix/view.ut", "hosts-fix/install.sh", "hosts-fix/hosts.js",
                     "personal/rule-tools.sh", "personal/rules/luci/platform-menu.json", "personal/rules/luci/platform-catalog.js",
                     "personal/rules/luci/menu.json", "personal/rules/luci/acl.json", "personal/previous.sha256",
                     "personal/rules/engine/schedule.sh", "personal/rules/engine/transaction.sh",
                     "personal/rules/engine/journal.sh", "personal/rules/engine/undo.lua",
                     "personal/rules/engine/xray.sh", "personal/rules/engine/filters.lua", "personal/rules/engine/filters.sh"):
            assert "mt3600be/"+name in members, name
        assert not any(x.endswith(("/hooks.awk","/options.json","/upstream.lua","/legacy.txt","/files.txt")) for x in members)
    compiled = (repository/"main.sh").read_text("utf-8")
    digest = (root/"SHA256SUMS").read_text().split()[0]
    version = release["ARCHIVE"].removeprefix("mt3600be-op25-").removesuffix(".tar.gz")
    # The command a user copies after a reset must fetch this exact installer.
    quick_start = (repository/"README.md").read_text("utf-8")
    pins = re.findall(r"https://raw\.githubusercontent\.com/Ghostdehole/gl-inet-onescript/mt3600be-op25-v([^/\s]+)/main\.sh", quick_start)
    assert set(pins) == {version}, f"Quick start points at {pins}, expected {version}"
    url = f"https://github.com/Ghostdehole/gl-inet-onescript/releases/tag/mt3600be-op25-v{version}"
    for guide in (quick_start, (component/"README.md").read_text("utf-8")):
        assert url + ")" in guide, f"Missing installer release link for {version}"
    assert f"version='{version}'" in (component/"personal/rules/engine/rpc.lua").read_text("utf-8"), "LuCI version differs"
    for assignment in (f"release=mt3600be-op25-v{version}", "archive=" + release["ARCHIVE"], "archive_sha=" + digest):
        assert assignment in compiled.splitlines(), "Downloader and release differ"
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
    dispatch.write_bytes(b'#!/bin/sh\ntest -f "$1" || exit 5\nprintf "%s\\n" "$2" > "$FIXTURE/called"\n')
    dispatch.chmod(0o755)
    def test(ok, option="check"):
        marker = root/"called"
        marker.unlink(missing_ok=True)
        result = subprocess.run([bash, "-c", 'export FIXTURE="$PWD" PATH="$PWD/bin:/usr/bin:/bin"; /bin/sh ./bootstrap "$1"', "_", option],
                                cwd=root, env=dict(os.environ,ARCHIVE=release["ARCHIVE"]), capture_output=True)
        assert (result.returncode==0)==ok and marker.exists()==ok,(result.stdout,result.stderr)
        if ok:
            assert marker.read_text().strip() == option
        assert not list((root/"fixture/tmp").glob("gl-onescript.*"))
    test(True)
    test(True,"passwall2")
    test(True,"routing-enhance")
    test(True,"sing-box-update")
    test(True,"all")
    test(True, "luci-fixes")
    test(True, "glinjector-upstream")
    test(True, "glinjector")
    test(False, "rollback-glinjector")
    test(False, "gl-login-fix")
    for patch in ("interfaces-fix", "channel-fix", "firewall-view-fix", "hosts-fix", "view-cache-fix", "quickstart-menu-fix"):
        test(True, patch)
        test(True, "uninstall-" + patch)
    test(False,"legacy")
    with (root/release["ARCHIVE"]).open("ab") as archive:
        archive.write(b"corrupt")
    test(False)
    model.write_bytes(b"glinet,other\n")
    test(False)
    print("PASS: portable bootstrap, fixed archive digest, altered archive rejection and model detection")
