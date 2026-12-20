"""Validate SpaceOrbit release tags, notes and bundle versions."""
from pathlib import Path
import plistlib
import re
import sys

TAG = re.compile(r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-(alpha|beta|rc)\.([1-9][0-9]*))?")
ROOT = Path(__file__).resolve().parents[2]


def validate_tag(tag):
    match = TAG.fullmatch(tag)
    if not match:
        raise ValueError("Expected vX.Y.Z or vX.Y.Z-alpha.N, -beta.N, -rc.N")
    return ".".join(match.group(1, 2, 3))


def validate_notes(notes, tag):
    lines = notes.splitlines()
    if not lines or lines[0] != f"# SpaceOrbit {tag}":
        raise ValueError("Release notes title must match the release tag")
    has_changes = False
    for line in lines[1:]:
        if not line.strip():
            continue
        if line.lstrip().startswith((chr(96) * 3, "~~~")) or re.search(r"[<>]", line):
            raise ValueError("Keep embedded documents and code blocks out of release notes")
        for url in re.findall(r"https?://[^\s<>()]+", line, re.I):
            if not re.match(r"https://github\.com/UpKiry/SpaceOrbit(?:/|[?#]|$)", url, re.I):
                raise ValueError("Keep external links out of release notes")
        has_changes |= not line.lstrip().startswith("#")
    if not has_changes:
        raise ValueError("Release notes need at least one change")


def main():
    if len(sys.argv) > 2:
        raise ValueError("Usage: check-release-metadata.py [vX.Y.Z[-stage.N]]")
    notes = (ROOT / "Docs/release-notes.md").read_text()
    title = notes.splitlines()[0] if notes else ""
    prefix = "# SpaceOrbit "
    if not title.startswith(prefix):
        raise ValueError("Missing release notes title")
    tag = sys.argv[1] if len(sys.argv) == 2 else title[len(prefix):]
    version = validate_tag(tag)
    validate_notes(notes, tag)
    builds = set()
    for target in ("SpaceOrbit", "SpatialPreview", "SpatialThumbnail"):
        with (ROOT / f"Config/{target}.plist").open("rb") as source:
            info = plistlib.load(source)
        if info.get("CFBundleShortVersionString") != version:
            raise ValueError(f"{target}: bundle version must be {version}")
        build = info.get("CFBundleVersion", "")
        if not re.fullmatch(r"[1-9][0-9]*", build):
            raise ValueError(f"{target}: build must be a positive integer")
        builds.add(build)
    if len(builds) != 1:
        raise ValueError("Bundle build numbers must match")
    print(f"Release metadata OK: {tag}, build {builds.pop()}")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, plistlib.InvalidFileException) as error:
        sys.exit(str(error))
