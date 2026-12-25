"""Run with python -m unittest test_add_miniforge in this directory."""
import io
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import Mock, patch

import add_miniforge


class AddMiniforgeTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.out_dir = Path(tmp.name)

    def run_main(self, version, *flavors, dry_run=False):
        names = [f"{flavor}-{version}-Linux-x86_64.sh" for flavor in flavors]
        assets = [
            {"name": name + suffix, "browser_download_url": f"https://example.org/{name}{suffix}"}
            for name in names for suffix in ("", ".sha256")
        ]
        release = {"tag_name": version, "prerelease": False, "assets": assets}
        responses = [Mock(json=lambda: [release])]
        responses.extend(Mock(text=f"{'a' * 64}  {name}\n") for name in names)
        with patch.object(add_miniforge, "out_dir", self.out_dir), \
                patch("requests.get", side_effect=responses), redirect_stdout(io.StringIO()) as stdout:
            return add_miniforge.main(dry_run=dry_run), stdout.getvalue()

    def test_dry_run_previews_the_script_without_writing_it(self):
        version = "26.5.3-0"
        status, preview = self.run_main(version, "Miniforge3", dry_run=True)
        self.assertEqual(status, 0)
        self.assertEqual(list(self.out_dir.iterdir()), [])
        self.assertEqual(self.run_main(version, "Miniforge3"), (0, version + "\n"))
        script = (self.out_dir / f"miniforge3-{version}").read_text()
        self.assertIn("install_script", script)
        self.assertIn(script, preview)
        self.assertEqual(self.run_main(version, "Miniforge3"), (1, ""))

    def test_two_definitions_report_one_version(self):
        version = "24.9.2-0"
        self.assertEqual(self.run_main(version, "Miniforge3", "Mambaforge"), (0, version + "\n"))
        self.assertEqual(sorted(p.name for p in self.out_dir.iterdir()),
                         [f"mambaforge-{version}", f"miniforge3-{version}"])

    def test_partial_release_preserves_existing_definition(self):
        version = "24.9.2-0"
        existing = self.out_dir / f"mambaforge-{version}"
        existing.write_text("existing\n")
        self.assertEqual(self.run_main(version, "Miniforge3", "Mambaforge"), (0, version + "\n"))
        self.assertTrue((self.out_dir / f"miniforge3-{version}").is_file())
        self.assertEqual(existing.read_text(), "existing\n")
        self.assertEqual(self.run_main(version, "Miniforge3", "Mambaforge"), (1, ""))
