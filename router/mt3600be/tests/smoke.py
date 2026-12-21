"""Offline installer tests. Only fixed system paths are relocated into a temporary tree."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile


sh = r"C:\Program Files\Git\bin\bash.exe" if os.name == "nt" else "/bin/bash"
script = (Path(__file__).resolve().parents[1] / "install.sh").read_text(encoding="utf-8")
assets = ["luci-theme-argon-3.2.0-r1.apk", "luci-app-argon-config-3.2.0-r1.apk",
          "luci-i18n-argon-config-zh-cn-3.2.0-r1.apk", "glinjector-3.0.7-r11.apk"]
with tempfile.TemporaryDirectory() as folder:
    root = Path(folder)
    def write(name, data):
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(data, encoding="utf-8", newline="\n")
        path.chmod(0o755)
        return path

    for prefix in ["/proc/gl-hw-info", "/tmp/sysinfo", "/etc/", "/lib/apk", "/rom/www", "/www/", "/tmp/gl-mt3600be.", "/usr/lib/lua/luci/controller/"]:
        script = script.replace(prefix, "./sandbox" + prefix)
    # /rom/www and /www/ overlap during replacement.
    script = script.replace("./sandbox/rom./sandbox/www/", "./sandbox/rom/www/")
    write("install.sh", script)
    write("quickstart-fix/install.sh", '#!/bin/sh\nprintf "%s\\n" "$*" >> "$FIXTURE/quickstart-fix-calls"\n')
    write("quickstart-fix/curl", "#!/bin/sh\nexit 0\n")
    write("quickstart-menu-fix/sidebar.js", "// fixture\n")
    view_patches = ("interfaces-fix", "channel-fix", "firewall-view-fix", "hosts-fix", "view-cache-fix")
    write("personal/pinned-packages.sh", """install_pinned_payload() {
for p in geoview luci-app-passwall2 luci-i18n-passwall2-zh-cn; do printf '%s\\n' "$p" >> "$FIXTURE/state"; done
}
""")
    write("personal/rule-tools.sh", "#!/bin/sh\nexit 0\n")
    write("personal/dns-kit.sh", "#!/bin/sh\nexit 0\n")
    write("sandbox/etc/version.build", "1204\n")
    for patch in (*view_patches, "quickstart-menu-fix"):
        write(patch + "/install.sh", '#!/bin/sh\nprintf "%s\\n" "$1" >> "$FIXTURE/' + patch + '-calls"\n')
    model = write("sandbox/tmp/sysinfo/board_name", "glinet,gl-mt3600be\n")
    write("sandbox/etc/glversion", "4.11.0\n")
    write("sandbox/etc/openwrt_release", "DISTRIB_RELEASE='25.12-SNAPSHOT'\n")
    arch = write("sandbox/etc/apk/arch", "aarch64_cortex-a53\ncustom_arch\n")
    write("sandbox/etc/apk/repositories.d/distfeeds.list", "stock\n")
    write("sandbox/etc/apk/keys/stock.pem", "mock\n")
    for path in ("sandbox/rom/www/gl_home.html", "sandbox/www/gl_home.html", "sandbox/www/cgi-bin/luci"):
        write(path, "#!/bin/sh\nexit 0\n")
    db = write("sandbox/lib/apk/db/installed", "P:libc\nA:aarch64_cortex-a53\n")
    write("bin/id", "#!/bin/sh\necho 0\n")
    write("bin/flock", "#!/bin/sh\nexit 0\n")
    write("bin/uci", "#!/bin/sh\nif [ \"$1\" = changes ]; then printf '%s' \"$PENDING\"; else echo ${LUCI:-1}; fi\n")
    write("bin/apk", '''#!/bin/sh
printf '%s\n' "$*" >>"$FIXTURE/calls"
case "$*" in
  --print-arch) echo "${APK_COMPILED_ARCH:-aarch64}"; exit 0 ;;
  "info -e "*)
    shift 2
    for spec do
        case "$spec" in *">"*) exit 1;; esac
        case "$spec" in
            glinjector=3.0.7-r10|glinjector=3.0.7-r9) exit 1 ;;
            glinjector=3.0.7-r11) [ "${UNKNOWN_GL:-0}" = 0 ] || exit 1 ;;
        esac
        pkg=${spec%=*}
        grep -Fxq "$pkg" "$FIXTURE/state" || exit 1
    done
    exit 0 ;;
  "list --installed "*) exit 0 ;;
esac
case "$*" in *"--allow-untrusted"*)
    case "$*" in *"--no-network"*"--repositories-file /dev/null"*) ;; *) exit 95;; esac
    if [ "${NEEDS_WGET:-0}" = 1 ] && ! grep -Fxq wget-ssl "$FIXTURE/state"; then exit 97; fi
esac
case "$*" in
    *" add "*"quickstart"*)
        # Model the actual beta2 solver: add ignores --arch for the system root.
        grep -Fxq aarch64_generic "$FIXTURE/sandbox/etc/apk/arch" || exit 96
        case "$*" in *"--root /"*|*"--arch "*) exit 98;; esac
        case "$*:${FAIL_STEP:-}" in
            *" --simulate "*:solve) exit 1 ;;
            *" --simulate "*) ;;
            *:commit) exit 1 ;;
            *:partial) echo A:aarch64_generic >> "$FIXTURE/sandbox/lib/apk/db/installed"; exit 1 ;;
        esac ;;
esac
case "$*" in
    *" add --simulate "*) exit 0 ;;
    *" update") test "${FAIL_STEP:-}" != update; exit $? ;;
    *" add "*)
        while [ "$1" != add ]; do shift; done
        shift
        for pkg do
            name=${pkg##*/}; name=${name%@passwall}; name=${name%-3.2.0-r1.apk}; name=${name%-3.0.7-r11.apk}
            printf '%s\n' "$name" >>"$FIXTURE/state"
        done
        exit 0 ;;
    *) exit 92 ;;
esac
''')
    sums = []
    for a in assets:
        b = write("assets/" + a, a).read_bytes()
        sums.append(hashlib.sha256(b).hexdigest() + "  " + a)
    write("assets/SHA256SUMS", "\n".join(sums) + "\n")
    def run(action, ok=True, **values):
        write("calls", "")
        if not (root / "state").is_file():
            write("state", "")
        p = subprocess.run([sh, "-c", 'export FIXTURE="$PWD" PATH="$PWD/bin:/usr/bin:/bin"; /bin/sh ./install.sh "$@"', "_", *action],
                           cwd=root, input=b"", capture_output=True, env={**os.environ, **values}, timeout=30)
        assert (p.returncode == 0) == ok, (action, p.returncode, (p.stdout + p.stderr).decode(errors="replace"))
        return (root / "calls").read_text()
    assert run([]) == ""
    model.write_text("glinet,other\n")
    assert run(["all"], False) == ""
    model.write_text("glinet,gl-mt3600be\n")
    assert " add " not in run(["check"], False, APK_COMPILED_ARCH="x86_64")
    arch.write_text("aarch64_generic\n")
    assert " add " not in run(["check"], False)
    arch.write_text("aarch64_cortex-a53\ncustom_arch\n")
    assert " add " not in run(["check"])
    assert " add " not in run(["istore"], False, PENDING="network.lan.proto='static'")
    assert " add " not in run(["argon"], False, LUCI="0")
    write("assets/" + assets[-1], "tampered!")
    assert " add " not in run(["all"], False)
    write("assets/" + assets[-1], assets[-1])
    # The firmware job exercises the real transaction and rollback. Here check
    # that every entry point stages the same r11 and dispatches the correct ABI.
    write("glinjector-upstream/install.sh", """#!/bin/sh
set -eu
[ "$#" = 3 ] && [ "$1" = install ] && [ "${2##*/}" = glinjector-3.0.7-r11.apk ] && [ -f "$2" ] && [ "$3" = /dev/null ] || exit 1
echo install-r11 >> "$FIXTURE/injector-calls"
apk info -e glinjector=3.0.7-r11 || apk --no-network --repositories-file /dev/null --allow-untrusted add "$2"
""")
    assert " add " in run(["5"], LUCI="0")
    assert " add " not in run(["glinjector-upstream"])
    assert " add " not in run(["glinjector"], False, UNKNOWN_GL="1")
    assert (root / "injector-calls").read_text().splitlines() == ["install-r11", "install-r11"]
    write("state", "")
    assert " add " not in run(["istore"], False, FAIL_STEP="update")
    original_arch = arch.read_bytes()
    for failure in ["solve", "commit"]:
        run(["quickstart"], False, FAIL_STEP=failure)
        assert arch.read_bytes() == original_arch
    run(["quickstart"], False, FAIL_STEP="partial")
    assert arch.read_bytes() == original_arch + b"aarch64_generic\n"
    db.write_bytes(b"P:libc\nA:aarch64_cortex-a53\n")
    arch.write_bytes(original_arch)
    seq = run(["1"])
    menu_calls = root / "quickstart-menu-fix-calls"
    assert menu_calls.read_text().splitlines()[-1] == "install"
    menu_calls.write_bytes(b"")
    assert " add " not in run(["luci-fixes"])
    assert not menu_calls.read_bytes()
    write("sandbox/usr/lib/lua/luci/controller/quickstart.lua", "fixture\n")
    assert " add " not in run(["luci-fixes"])
    assert menu_calls.read_text().splitlines() == ["install"]
    for action, operation in [("quickstart-menu-fix", "install"), ("uninstall-quickstart-menu-fix", "uninstall")]:
        assert " add " not in run([action])
        assert menu_calls.read_text().splitlines()[-1] == operation
    for patch in view_patches:
        calls = root / (patch + "-calls")
        assert calls.read_text().splitlines()[-1] == "install"
        cache_calls = root / "view-cache-fix-calls"
        previous = cache_calls.read_text().splitlines()
        assert " add " not in run([patch])
        assert cache_calls.read_text().splitlines() == previous + ["install"], patch
        assert " add " not in run(["uninstall-" + patch])
        assert calls.read_text().splitlines()[-1] == "uninstall"
    store = "https://istore.istoreos.com/repo-apk/"
    feeds = ("all/store", "all/nas_luci", "aarch64_generic/nas",
             "all/linkease-noarch", "aarch64_generic/linkease-bin")
    calls = [s.split() for s in seq.splitlines() if "/all/nas_luci/packages.adb" in s]
    assert len(calls) == 3, calls
    for args, action in zip(calls, (["update"], ["add", "--simulate"], ["add"])):
        assert "--allow-untrusted" not in args and "--keys-dir" in args
        assert [args[i+1] for i, a in enumerate(args) if a == "--repository"] == [
            store + f + "/packages.adb" for f in feeds]
        start = args.index(action[0])
        assert args[start:start+len(action)] == action
        assert ("--simulate" in args) == ("--simulate" in action)
    assert not any("linkease-" in s and "/all/nas_luci/packages.adb" not in s
                   for s in seq.splitlines())
    assert "tcping@passwall" in seq and "sing-box@passwall" in seq
    assert seq.count(" add ") == 9
    assert " add " not in run(["all"])
    write("state", "")
    seq = run(["argon"], NEEDS_WGET="1")
    assert any(" add " in s and "wget-ssl" in s and "distfeeds.list" in s and "--allow-untrusted" not in s for s in seq.splitlines())
    assert arch.read_bytes() == original_arch + b"aarch64_generic\n"
    print("PASS menu, model, read-only status, LuCI gate, tamper, r11 from all public entry points, unknown revision refusal, failed feed, all, idempotence, real arch-file semantics and rollback, signed stock dependencies")
