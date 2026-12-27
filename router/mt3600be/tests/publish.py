"""Offline publication tests. No GitHub credentials, Git repository or network are needed."""
from copy import deepcopy
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch


source = Path(__file__).resolve().parents[1] / "build/publish.py"
spec = importlib.util.spec_from_file_location("mt_publish", source)
app = importlib.util.module_from_spec(spec)
spec.loader.exec_module(app)
TAG = "mt3600be-op25-v1.10.0"
SHA = "a" * 40
NAME = "mt3600be-op25-1.10.0.tar.gz"


class Publication(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.dist = self.root / "dist"
        self.dist.mkdir()
        self.notes = self.root / "RELEASE.md"
        self.notes.write_bytes("发行说明\n".encode())
        self.bundle(b"tested archive")
        self.files = {}
        for path in self.dist.iterdir():
            self.files[path.name] = dict(name=path.name, state="uploaded", size=path.stat().st_size,
                                         digest="sha256:" + hashlib.sha256(path.read_bytes()).hexdigest())
        self.draft = dict(id=127, tag_name=TAG, draft=True, prerelease=False, immutable=False,
                          target_commitish=SHA, author={"login": "github-actions[bot]"},
                          name="GL-MT3600BE · OpenWrt 25 · 1.10.0", body="发行说明\r\n",
                          published_at=None, assets=[])
        self.old = dict(id=1, draft=False, prerelease=False, tag_name="mt3600be-op25-v1.9.12")
        self.row = None
        self.actions = []
        self.lost = set()
        self.invisible = self.upload_lag = self.latest_lag = 0
        self.extra = []
        self.live = None
        self.target = SHA
        self.env = dict(GITHUB_EVENT_NAME="push", GITHUB_REF_NAME=TAG, GITHUB_REF="refs/tags/" + TAG,
                        GITHUB_REPOSITORY=app.REPO, GH_REPO=app.REPO, GITHUB_SHA=SHA)
        self.enterContext(patch.dict(os.environ, self.env, clear=True))
        self.enterContext(patch.object(app, "ROOT", self.root))
        self.enterContext(patch.object(app.time, "sleep"))
        self.git = self.enterContext(patch.object(app.subprocess, "check_output", return_value=SHA + "\n"))
        self.gh = self.enterContext(patch.object(app, "gh", side_effect=self.github))

    def bundle(self, data):
        digest = hashlib.sha256(data).hexdigest()
        (self.dist / NAME).write_bytes(data)
        (self.dist / "SHA256SUMS").write_bytes(f"{digest}  {NAME}\n".encode())
        (self.root / "main.sh").write_bytes(f"release={TAG}\narchive={NAME}\narchive_sha={digest}\n".encode())

    def github(self, *args):
        if args == ("api", "--paginate", "--slurp", app.API + "/releases?per_page=100"):
            # The wanted release is beyond the first hundred results.
            rows = self.extra.copy()
            if self.row and self.invisible:
                self.invisible -= 1
            elif self.row and self.row["assets"] and self.upload_lag:
                self.upload_lag -= 1
                rows.append(dict(self.row, assets=[]))
            elif self.row:
                rows.append(self.row)
            return json.dumps([[self.old] + [dict(self.old, id=i) for i in range(2, 101)], rows])
        if args == ("api", app.API + "/git/ref/tags/" + TAG):
            return json.dumps(dict(ref="refs/tags/" + TAG, object=dict(type="commit", sha=self.target)))
        if args == ("api", app.API + "/releases/127"):
            return json.dumps(self.row)
        if args == ("api", app.API + "/releases/latest"):
            if self.live:
                return json.dumps(self.live)
            if not self.row["draft"] and self.latest_lag:
                self.latest_lag -= 1
                return json.dumps(self.old)
            return json.dumps(self.old if self.row["draft"] else self.row)
        if args[:4] == ("api", "--method", "POST", app.API + "/releases"):
            self.assertIsNone(self.row)
            self.assertEqual(args[4:], ("-f", "tag_name=" + TAG, "-f", "target_commitish=" + SHA,
                                        "-f", "name=" + self.draft["name"], "-f", "body=发行说明", "-F", "draft=true"))
            self.row = deepcopy(self.draft)
            self.actions.append("create")
        elif args[:5] == ("release", "upload", TAG, "--repo", app.REPO):
            names = [Path(path).name for path in args[5:]]
            self.assertTrue(self.row["draft"])
            self.assertFalse(set(names) & {f["name"] for f in self.row["assets"]})
            self.actions.append(("upload", *names))
            if "partial" in self.lost:
                self.lost.remove("partial")
                self.row["assets"].append(self.files[names[0]])
                raise subprocess.CalledProcessError(1, args)
            self.row["assets"].extend(self.files[n] for n in names)
        elif args == ("api", "--method", "PATCH", app.API + "/releases/127",
                      "-F", "draft=false", "-f", "make_latest=true"):
            self.assertTrue(self.row["draft"])
            self.assertCountEqual(self.row["assets"], list(self.files.values()))
            self.row.update(draft=False, published_at="2026-12-27T12:00:00Z")
            self.actions.append("publish")
        else:
            self.fail(f"Unexpected GitHub call {args}")
        action = "upload" if isinstance(self.actions[-1], tuple) else self.actions[-1]
        if action in self.lost:
            self.lost.remove(action)
            raise subprocess.TimeoutExpired(args, 90)
        return json.dumps(self.row)

    def publish(self):
        app.publish(self.dist, self.notes)

    def test_delayed_draft_lost_write_receipts_and_idempotent_rerun(self):
        self.invisible, self.upload_lag, self.latest_lag = 2, 1, 1
        self.lost.update(("create", "upload", "publish"))
        self.publish()
        self.publish()
        self.assertEqual(self.actions, ["create", ("upload", "SHA256SUMS", NAME), "publish"])

    def test_upload_receipt_can_be_visible_before_the_file_list(self):
        self.upload_lag = 2
        self.publish()
        self.assertEqual(self.actions, ["create", ("upload", "SHA256SUMS", NAME), "publish"])

    def test_interrupted_upload_only_adds_the_missing_file(self):
        self.row = deepcopy(self.draft)
        self.lost.add("partial")
        self.publish()
        self.assertEqual(self.actions, [("upload", "SHA256SUMS", NAME), ("upload", NAME), "publish"])

    def test_invisible_draft_is_never_created_twice(self):
        self.invisible = 100
        with self.assertRaises(RuntimeError):
            self.publish()
        self.assertEqual(self.actions, ["create"])

    def test_ambiguous_or_unowned_drafts_are_never_edited(self):
        for change in (dict(author={"login": "someone"}), dict(target_commitish="b" * 40),
                       dict(body="edited"), dict(published_at="earlier"), dict(prerelease=True)):
            self.row = dict(self.draft, **change)
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.publish()
        self.row = self.draft
        self.extra = [dict(self.draft, id=128)]
        with self.assertRaises(ValueError):
            self.publish()
        self.assertFalse(self.actions)

    def test_mismatched_assets_never_get_replaced_or_published(self):
        a = self.files[NAME]
        for assets in ([a, a], [dict(a, name="other")], [dict(a, digest=None)], [dict(a, size=1)],
                       [dict(a, digest="sha256:" + "0" * 64)], [dict(a, state="starter")]):
            self.row = dict(self.draft, assets=assets)
            with self.subTest(assets=assets), self.assertRaises(ValueError):
                self.publish()
        self.row = dict(self.draft, assets=[a], draft=False, published_at="yesterday")
        with self.assertRaises(ValueError):
            self.publish()
        self.assertFalse(self.actions)

    def test_newer_public_version_blocks_draft_even_on_another_page(self):
        self.old["tag_name"] = "mt3600be-op25-v1.11.0"
        for row in (None, self.draft, dict(self.draft, draft=False, published_at="yesterday",
                                         assets=list(self.files.values()))):
            self.row = row
            with self.assertRaisesRegex(ValueError, "newer"):
                self.publish()
        self.assertFalse(self.actions)

    def test_latest_moving_ahead_while_the_listing_is_stale_stops_publication(self):
        self.row = dict(self.draft, assets=list(self.files.values()))
        for replacement in ("mt3600be-op25-v1.10.1", "unrelated", TAG):
            self.live = dict(self.old, tag_name=replacement)
            with self.subTest(replacement=replacement), self.assertRaises(ValueError):
                self.publish()
        self.assertFalse(self.actions)

    def test_latest_must_independently_confirm_both_assets(self):
        self.row = dict(self.draft, draft=False, published_at="today", assets=list(self.files.values()))
        self.live = dict(self.row, assets=self.row["assets"][:1])
        with self.assertRaisesRegex(ValueError, "Incomplete public"):
            self.publish()
        self.assertFalse(self.actions)

    def test_annotated_tags_must_resolve_to_the_tested_commit(self):
        obj = "b" * 40
        ref = dict(ref="refs/tags/" + TAG, object=dict(type="tag", sha=obj))
        annotation = dict(sha=obj, tag=TAG, object=dict(type="commit", sha=SHA))
        self.gh.side_effect = [json.dumps(ref), json.dumps(annotation)]
        app.check_tag(TAG, SHA)
        self.gh.assert_called_with("api", app.API + "/git/tags/" + obj)
        self.gh.side_effect = [json.dumps(ref), json.dumps(dict(annotation, tag="other"))]
        with self.assertRaisesRegex(ValueError, "annotated tag"):
            app.check_tag(TAG, SHA)

    def test_tag_movement_or_draft_replacement_after_upload_stops_the_patch(self):
        def change_after_upload(*args):
            result = self.github(*args)
            if args[:2] == ("release", "upload"):
                if mode == "tag":
                    self.target = "b" * 40
                else:
                    self.row["id"] = 128
            return result

        self.gh.side_effect = change_after_upload
        for mode in ("tag", "id"):
            self.target, self.row = SHA, None
            self.actions.clear()
            with self.subTest(mode=mode), self.assertRaises(ValueError):
                self.publish()
            self.assertEqual(self.actions, ["create", ("upload", "SHA256SUMS", NAME)])

    def test_only_matching_tag_push_and_checked_out_commit_can_publish(self):
        for change in (dict(GITHUB_EVENT_NAME="workflow_dispatch"), dict(GITHUB_REF="refs/heads/master"),
                       dict(GITHUB_REF_NAME="bad"), dict(GITHUB_REPOSITORY="other/repo"), dict(GH_REPO="fork")):
            with patch.dict(os.environ, change), self.assertRaises(ValueError):
                self.publish()
        self.git.return_value = "b" * 40
        with self.assertRaises(ValueError):
            self.publish()
        self.gh.assert_not_called()
        self.git.return_value = SHA
        self.target = "b" * 40
        with self.assertRaisesRegex(ValueError, "Tag"):
            self.publish()
        self.assertFalse(self.actions)

    def test_artifact_pair_must_match_the_checked_out_downloader(self):
        (self.dist / "extra").touch()
        with self.assertRaises(ValueError):
            self.publish()
        (self.dist / "extra").unlink()
        (self.dist / "SHA256SUMS").write_bytes(b"corrupt")
        with self.assertRaises(ValueError):
            self.publish()
        original = (self.root / "main.sh").read_bytes()
        self.bundle(b"different but self-consistent pair")
        (self.root / "main.sh").write_bytes(original)
        with self.assertRaisesRegex(ValueError, "Installer pin"):
            self.publish()
        self.gh.assert_not_called()


if __name__ == "__main__":
    unittest.main()
