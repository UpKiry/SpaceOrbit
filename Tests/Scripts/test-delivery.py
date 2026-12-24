"""Exercise the CI path filter and release script offline in disposable directories."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class ScopeTests(unittest.TestCase):
    def test_build_scope(self):
        with tempfile.TemporaryDirectory() as temp:
            def git(*args):
                return subprocess.check_output(["git", *args], cwd=temp, text=True).strip()

            def scope(base):
                return subprocess.check_output(["bash", ROOT / "Tests/Scripts/needs-macos.sh", base],
                                               cwd=temp, text=True).strip()

            git("init", "-q")
            git("config", "user.name", "CI fixture")
            git("config", "user.email", "ci@example.invalid")
            git("config", "commit.gpgsign", "false")
            git("commit", "--allow-empty", "-qm", "base")
            base = git("rev-parse", "HEAD")
            for name, expected in [("Docs/roadmap.md", "false"), ("Docs/Design/Interface.md", "false"),
                                   ("Docs/third-party-notices.md", "true"), ("Docs/Design/Logo.svg", "true"),
                                   (".github/workflows/macos-ci.yml", "true"), ("Sources/App.swift", "true")]:
                path = Path(temp) / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(name)
                git("add", "--", name)
                git("commit", "-qm", name)
                self.assertEqual(scope(base), expected, name)
                base = git("rev-parse", "HEAD")
            git("mv", "Sources/App.swift", "README.md")
            git("commit", "-qm", "rename")
            self.assertEqual(scope(base), "true")
            self.assertEqual(scope(""), "true")
            self.assertEqual(scope("0" * 40), "true")


# No credentials or network. Record the only two write operations separately.
FAKE_GH = '''#!/bin/bash
set -eu
case "$*" in
    *matching-refs*)
        if [[ "$FAULT" == api ]]; then exit 1; fi
        if [[ "$FAULT" == tag ]]; then echo "refs/tags/$RELEASE_TAG"; fi ;;
    *--paginate*)
        if [[ -e created || "$FAULT" == existing ]]; then echo 42; fi ;;
    'release create '*)
        [[ " $* " == *' --draft '* && " $* " == *' --prerelease '* && " $* " == *' --latest=false '* ]]
        printf '%s\\n' "$@" > created ;;
    'api --method PATCH '*)
        [[ -e created && "$*" == *'/releases/42 '* && "$*" == *'draft=false'* && "$*" == *'make_latest=false'* ]]
        touch published ;;
    */releases/42) if [[ -e published ]]; then cat public.json; else cat draft.json; fi ;;
    */git/ref/tags/*) echo "$GITHUB_SHA" ;;
    *) exit 2 ;;
esac
'''


class DeliveryTests(unittest.TestCase):
    def simulate(self, mode, fault=""):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for folder in ("Tests", "Scripts", "Docs"):
                (root / folder).symlink_to(ROOT / folder, target_is_directory=True)
            gh = root / "gh"
            gh.write_text(FAKE_GH)
            gh.chmod(0o700)
            tag = (ROOT / "Docs/release-notes.md").read_text().splitlines()[0].split()[-1]
            sha = "a" * 40
            dist = root / "dist"
            dist.mkdir()
            (dist / "COMMIT").write_text("wrong" if fault == "commit" else sha)
            names = [f"SpaceOrbit-{tag}-arm64.zip"] + [f"{name}.orbit" for name in
                     ("3MF", "CAD", "Sculta", "glTF", "Scene", "GCode", "PointCloud")]
            assets = []
            for name in names:
                data = name.encode()
                (dist / name).write_bytes(data)
                assets.append(dict(name=name, size=len(data), state="uploaded",
                                   digest="sha256:" + hashlib.sha256(data).hexdigest()))
            if fault == "digest":
                assets[0]["digest"] = assets[1]["digest"]
            if fault == "extra":
                assets.append(dict(assets[0], name="COMMIT"))
            if fault == "missing":
                (dist / names[-1]).unlink()
            for draft, name in [(True, "draft.json"), (False, "public.json")]:
                release = dict(tag_name=tag, target_commitish=sha, draft=draft, prerelease=True, assets=assets)
                (root / name).write_text(json.dumps(release))
            env = dict(PATH=temp + os.pathsep + os.environ["PATH"], GITHUB_REPOSITORY="UpKiry/SpaceOrbit",
                       GITHUB_SHA=sha, RELEASE_MODE=mode, RELEASE_TAG=tag, GITHUB_REF="refs/heads/main",
                       RUNNER_TEMP=temp, GITHUB_STEP_SUMMARY=str(root / "summary"), FAULT=fault)
            run = subprocess.run(["bash", "Scripts/create-release.sh"], cwd=temp, env=env, capture_output=True, text=True)
            self.assertEqual(run.returncode == 0, not fault, run.stdout + run.stderr)
            self.assertEqual((root / "published").exists(), mode == "prerelease" and not fault)
            self.assertEqual((root / "created").exists(), fault in ("", "digest", "extra"))
            if (root / "created").exists():
                args = (root / "created").read_text().splitlines()
                self.assertCountEqual([a for a in args if a.startswith("dist/")], [f"dist/{n}" for n in names])

    def test_draft_and_prerelease(self):
        self.simulate("draft")
        self.simulate("prerelease")

    def test_block_publication(self):
        for fault in ("api", "existing", "tag", "commit", "missing", "digest", "extra"):
            with self.subTest(fault=fault):
                self.simulate("prerelease", fault)


if __name__ == "__main__":
    unittest.main()
