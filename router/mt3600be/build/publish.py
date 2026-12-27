"""Publish the tested MT3600BE pair from its tag push, resuming only a matching draft."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import time


REPO = "Ghostdehole/gl-inet-onescript"
API = "repos/" + REPO
TAG = re.compile(r"mt3600be-op25-v([0-9]+\.[0-9]+\.[0-9]+)")
ROOT = Path(__file__).resolve().parents[3]
DELAYS = (0, 1, 2, 3, 5, 8, 13, 21)


def gh(*args):
    timeout = 90 if args[:2] == ("release", "upload") else 30
    return subprocess.check_output(["gh", *args], text=True, encoding="utf-8", timeout=timeout)


def local_files(dist, tag, version):
    name = f"mt3600be-op25-{version}.tar.gz"
    if (dist.is_symlink() or {p.name for p in dist.iterdir()} != {name, "SHA256SUMS"}
            or any(p.is_symlink() or not p.is_file() for p in dist.iterdir())):
        raise ValueError("Expected exactly the tested archive and SHA256SUMS")
    archive = dist / name
    with archive.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    sums = (dist / "SHA256SUMS").read_bytes()
    if not archive.stat().st_size or sums != f"{digest}  {name}\n".encode():
        raise ValueError("Archive checksum mismatch")
    bootstrap = (ROOT / "main.sh").read_text("utf-8").splitlines()
    for key, value in (("release", tag), ("archive", name), ("archive_sha", digest)):
        if [line for line in bootstrap if line.startswith(key + "=")] != [key + "=" + value]:
            raise ValueError("Installer pin mismatch: " + key)
    return {name: (archive.stat().st_size, "sha256:" + digest),
            "SHA256SUMS": (len(sums), "sha256:" + hashlib.sha256(sums).hexdigest())}


def check_tag(tag, sha):
    ref = json.loads(gh("api", API + "/git/ref/tags/" + tag))
    obj = ref["object"]
    if obj["type"] == "tag" and re.fullmatch("[a-f0-9]{40}", obj["sha"]):
        annotated = json.loads(gh("api", API + "/git/tags/" + obj["sha"]))
        if annotated["tag"] != tag or annotated["sha"] != obj["sha"]:
            raise ValueError("Unexpected annotated tag")
        obj = annotated["object"]
    if ref["ref"] != "refs/tags/" + tag or obj["type"] != "commit" or obj["sha"] != sha:
        raise ValueError("Tag no longer points to the tested commit")


def missing_files(row, tag, sha, title, notes, files):
    if (row["tag_name"] != tag or row["target_commitish"] != sha or row["prerelease"] is not False
            or type(row["draft"]) is not bool
            or row["author"]["login"] != "github-actions[bot]" or row["name"] != title
            or row["body"].replace("\r\n", "\n").strip() != notes
            or type(row["id"]) is not int or row["id"] <= 0
            or (row["draft"] and (row.get("published_at") or row.get("immutable") is not False))):
        raise ValueError("Release ownership, notes or target conflict")
    missing = set(files)
    for asset in row["assets"]:
        name = asset["name"]
        if (name not in missing or asset["state"] != "uploaded"
                or (asset["size"], asset.get("digest")) != files[name]):
            raise ValueError("Unexpected, duplicate or unverified asset: " + name)
        missing.remove(name)
    if not row["draft"] and (missing or not row.get("published_at")):
        raise ValueError("Incomplete public release")
    return missing


def publish(dist, notes_file):
    tag, sha = os.environ["GITHUB_REF_NAME"], os.environ["GITHUB_SHA"]
    match = TAG.fullmatch(tag)
    if (not match or os.environ["GITHUB_REPOSITORY"] != REPO or os.getenv("GH_REPO", REPO) != REPO
            or os.environ["GITHUB_EVENT_NAME"] != "push" or os.environ["GITHUB_REF"] != "refs/tags/" + tag
            or not re.fullmatch("[0-9a-f]{40}", sha)
            or subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip() != sha):
        raise ValueError("Only the checked-out MT3600BE tag push can publish")
    version = match.group(1)
    title = "GL-MT3600BE · OpenWrt 25 · " + version
    files = local_files(dist, tag, version)
    if notes_file.is_symlink() or not (notes := notes_file.read_text("utf-8").strip()):
        raise ValueError("Missing release notes")

    target_version = tuple(map(int, version.split(".")))

    def newer(row):
        other = TAG.fullmatch(row["tag_name"])
        return (other and row["tag_name"] != tag and
                tuple(map(int, other.group(1).split("."))) >= target_version)

    # A failed write may have succeeded remotely. Always read back before deciding what is missing.
    created = promoted = False
    uploaded = set()
    release_id = last_error = None
    for delay in DELAYS:
        time.sleep(delay)
        try:
            pages = json.loads(gh("api", "--paginate", "--slurp", API + "/releases?per_page=100"))
            if not pages or not all(isinstance(page, list) for page in pages):
                raise ValueError("Incomplete release inventory")
            rows = [row for page in pages for row in page]
            public = [row for row in rows if not row["draft"] and not row["prerelease"]]
            matches = [row for row in rows if row["tag_name"] == tag]
            if len(matches) > 1 or any(newer(row) for row in public):
                raise ValueError("Duplicate tag or newer public MT3600BE release")
            check_tag(tag, sha)
            if not matches:
                if not created and release_id is None:
                    created = True
                    receipt = json.loads(gh("api", "--method", "POST", API + "/releases",
                                            "-f", "tag_name=" + tag, "-f", "target_commitish=" + sha,
                                            "-f", "name=" + title, "-f", "body=" + notes, "-F", "draft=true"))
                    if not receipt["draft"]:
                        raise ValueError("Expected a draft release")
                    missing_files(receipt, tag, sha, title, notes, files)
                    release_id = receipt["id"]
                continue
            listed_id = matches[0]["id"]
            if (type(listed_id) is not int or listed_id <= 0
                    or (release_id is not None and listed_id != release_id)):
                raise ValueError("Release was replaced during publication")
            # A listing can lag behind an upload whose acknowledgement was lost.
            release_id = listed_id
            row = json.loads(gh("api", API + "/releases/" + str(release_id)))
            if row["id"] != release_id:
                raise ValueError("Unexpected release identity")
            missing = missing_files(row, tag, sha, title, notes, files)
            if missing:
                if not promoted and (pending := missing - uploaded):
                    gh("release", "upload", tag, "--repo", REPO, *(str(dist / n) for n in sorted(pending)))
                    uploaded.update(pending)
                continue
            latest = json.loads(gh("api", API + "/releases/latest")) if public else None
            if latest and (newer(latest) or not TAG.fullmatch(latest["tag_name"])):
                raise ValueError("A newer or unrelated release became latest")
            if latest and latest["tag_name"] == tag:
                if latest["id"] != release_id or latest["draft"]:
                    raise ValueError("Latest release identity changed")
                missing_files(latest, tag, sha, title, notes, files)
                print("Verified", tag, sha, *sorted(files))
                return
            if row["draft"] and not promoted:
                promoted = True
                gh("api", "--method", "PATCH", API + "/releases/" + str(release_id),
                   "-F", "draft=false", "-f", "make_latest=true")
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired, json.JSONDecodeError) as error:
            last_error = error
    raise RuntimeError("Publication could not be confirmed. Inspect the release before retrying.") from last_error


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dist", type=Path)
    parser.add_argument("--notes", type=Path, default=ROOT / "router/mt3600be/RELEASE.md")
    args = parser.parse_args()
    publish(args.dist, args.notes)
