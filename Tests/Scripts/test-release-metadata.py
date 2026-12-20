"""Regression checks for release metadata validation."""
from pathlib import Path
import runpy
import unittest

validator = runpy.run_path(str(Path(__file__).with_name("check-release-metadata.py")))


class ReleaseMetadataTests(unittest.TestCase):
    def test_tags(self):
        for tag in ("v0.1.0", "v0.2.0-alpha.1", "v1.0.0-beta.2", "v1.0.0-rc.1"):
            self.assertEqual(validator["validate_tag"](tag), tag[1:].split("-")[0])
        for tag in ("0.1.0", "v01.1.0", "v1.0.0-beta.0", "v1.0.0-preview.1", "v1.0.0-rc.01"):
            with self.assertRaises(ValueError):
                validator["validate_tag"](tag)

    def test_notes(self):
        title = "# SpaceOrbit v0.1.0\n"
        validator["validate_notes"](title + "\n- 修复预览\n", "v0.1.0")
        for note in ("# SpaceOrbit v0.2.0\n- 修复预览", title + "- https://example.com/source",
                     title + "<details>许可</details>", title):
            with self.assertRaises(ValueError):
                validator["validate_notes"](note, "v0.1.0")


if __name__ == "__main__":
    unittest.main()
