"""Exercise the feed-probe boundary and init lifecycle without touching the host."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SOURCE = Path(__file__).resolve().parent
SHELL = shutil.which("sh") or r"C:\Program Files\Git\bin\bash.exe"
FLAGS = ["--fail", "--show-error", "--max-time", "5", "-o", "/dev/null", "-s", "-L"]
BASE = "https://mirror.example/base/packages.adb"


def text_file(path, data):
    path.write_bytes(data.encode())
    path.chmod(0o755)


class FeedTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.commands = self.root / "bin"
        self.commands.mkdir()
        self.shell_root = self.root.as_posix()
        if os.name == "nt":
            drive, tail = self.shell_root.split(":", 1)
            self.shell_root = "/" + drive.lower() + tail
        self.env = {**os.environ, "FIXTURE": self.shell_root}
        self.write("feeds", BASE + "\n")
        # Stand-ins for the real TLS transport and native APK verifier. The router
        # integration test exercises those binaries with the GL-signed index.
        self.write("bin/probe-transport", """#!/bin/sh
printf '%s\\n' "$@" > "$FIXTURE/args"
case "$*" in
    *'--output '*) ;;
    *) exit 42 ;;
esac
while [ "$1" != --output ]; do shift; done
cat "$FIXTURE/body" > "$2"
exit "${TRANSPORT_RC:-0}"
""")
        self.write("bin/apk", """#!/bin/sh
case "$*" in
    *' verify '*) for arg do file=$arg; done
                  grep -Eq '^signed-(index|package)$' "$file" ;;
    adbdump*) if grep -qx signed-index "$2"; then echo '#%SCHEMA: 78646E69'
              else echo '#%SCHEMA: 676B6370'; fi ;;
    *) exit 1 ;;
esac
""")
        wrapper = (SOURCE / "curl").read_text().replace(
            "feeds=/etc/apk/repositories.d/distfeeds.list", 'feeds="$FIXTURE/feeds"'
        ).replace("real_curl=/usr/bin/curl", 'real_curl="$FIXTURE/bin/probe-transport"')
        self.write("curl", wrapper)

    def write(self, name, contents):
        text_file(self.root / name, contents)

    def call(self, script, args, **env):
        result = subprocess.run(
            [SHELL, "-c", 'PATH="$FIXTURE/bin:$PATH"; export PATH; exec sh "$@"', "test", script, *args],
            cwd=self.root, env={**self.env, **env}, capture_output=True, text=True,
        )
        self.output = result.stdout + result.stderr
        return result.returncode

    def probe(self, body, **env):
        self.write("body", body + "\n")
        return self.call("curl", [*FLAGS, BASE + ".asc"], **env)

    def test_configured_index(self):
        self.assertEqual(self.probe("signed-index"), 0, self.output)
        args = (self.root / "args").read_text().splitlines()
        self.assertEqual(args[-1], BASE)
        self.assertIn("=https", args)
        self.assertNotIn(BASE + ".asc", args)

    def test_real_failures(self):
        for body, transport in [("signed-index", "22"), ("signed-index", "28"),
                                ("<html>portal</html>", "0"), ("unsigned", "0"), ("signed-package", "0")]:
            with self.subTest(body=body, curl_code=transport):
                self.assertNotEqual(self.probe(body, TRANSPORT_RC=transport), 0, self.output)

    def test_other_curl_calls_pass_through_exactly(self):
        for args in [[*FLAGS, "https://other.example/base/packages.adb.asc"],
                     [*FLAGS, "https://mirror.example/base/Packages.sig"],
                     ["--max-time", "30", BASE + ".asc"], ["--version"]]:
            self.assertEqual(self.call("curl", args), 42, self.output)
            self.assertEqual((self.root / "args").read_text().splitlines(), args)

    def test_service_patch_idempotence_and_removal(self):
        for directory in ["etc", "etc/init.d", "libexec", "bundle"]:
            (self.root / directory).mkdir()
        init = """#!/bin/sh
start_service() {
    procd_open_instance
    procd_set_param command /usr/sbin/quickstart serve --unix /var/run/quickstart/local.sock
    procd_set_param respawn
    procd_close_instance
}
[ "$1" != running ]
"""
        self.write("etc/init.d/quickstart", init)
        self.write("bundle/curl", (SOURCE / "curl").read_text())
        installer = (SOURCE / "install.sh").read_text().replace(
            "/etc/init.d", self.shell_root + "/etc/init.d"
        ).replace("/usr/libexec/mt3600be-quickstart", self.shell_root + "/libexec/mt3600be-quickstart"
        ).replace("[ -x /usr/bin/curl ]", '[ -x "$FIXTURE/bin/probe-transport" ]')
        self.write("bundle/install.sh", installer)
        self.write("bin/id", "#!/bin/sh\necho 0\n")
        self.write("bin/flock", "#!/bin/sh\nexit 0\n")
        if os.name == "nt":
            # Git Bash on NTFS cannot reproduce root-owned Unix mode changes.
            self.write("bin/mkdir", '#!/bin/sh\nif [ "$1" = -m ]; then shift 2; fi\nexec /usr/bin/mkdir "$@"\n')
            self.write("bin/chmod", "#!/bin/sh\nexit 0\n")
            self.write("bin/cp", '#!/bin/sh\nif [ "$1" = -p ]; then shift; fi\nexec /usr/bin/cp "$@"\n')
        action = lambda value: self.call("bundle/install.sh", [value])
        self.assertEqual(action("install"), 0, self.output)
        self.assertEqual(action("check"), 0, self.output)
        self.assertEqual(action("install"), 0, self.output)
        path = self.root / "etc/init.d/quickstart"
        self.assertEqual(path.read_text().count("procd_append_param env"), 1)
        self.assertEqual(action("remove"), 0, self.output)
        self.assertEqual(path.read_text(), init)
        self.assertFalse((self.root / "libexec/mt3600be-quickstart/curl").exists())
        self.write("etc/init.d/quickstart", init.replace(" serve --unix", " changed --unix"))
        self.assertNotEqual(action("install"), 0, self.output)
        self.assertNotIn("procd_append_param", path.read_text())
        self.assertFalse((self.root / "libexec/mt3600be-quickstart/curl").exists())


if __name__ == "__main__":
    unittest.main()
