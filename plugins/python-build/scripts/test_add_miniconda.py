import io
import tempfile
import unittest
from contextlib import ExitStack, redirect_stdout
from pathlib import Path
from unittest.mock import Mock, call, patch

from requests import HTTPError
from requests_html import HTML

import add_miniconda as conda


def index(*installers):
    rows = "".join(f"<tr><td>{name}</td><td>1M</td><td>today</td><td>{digest}</td></tr>"
                   for name, digest in installers)
    return HTML(html="<table><tr><th>Filename</th><th>Size</th><th>Last Modified</th>"
                     f"<th>SHA256</th></tr>{rows}</table>")


class MinicondaReleaseTests(unittest.TestCase):
    def setUp(self):
        stack = ExitStack()
        self.addCleanup(stack.close)
        self.out = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        stack.enter_context(patch.object(conda, "out_dir", self.out))
        session = stack.enter_context(patch.object(conda.requests_html, "HTMLSession"))
        self.get = session.return_value.__enter__.return_value.get
        self.indexes = {}
        self.get.side_effect = lambda url, timeout: Mock(html=self.indexes[url])

    def run_cli(self, *args):
        with redirect_stdout(io.StringIO()) as stdout:
            conda.main(args)
        return stdout.getvalue()

    def test_miniconda_release_preserves_python_platform_and_checksum(self):
        older_intel = ("Miniconda3-py313_25.7.0-2-MacOSX-x86_64.sh", "1" * 64)
        py313 = [
            ("Miniconda3-py313_26.9.4-1-Linux-x86_64.sh", "a" * 64),
            ("Miniconda3-py313_26.9.4-1-Linux-aarch64.sh", "b" * 64),
            ("Miniconda3-py313_26.9.4-1-MacOSX-arm64.sh", "c" * 64),
        ]
        py314 = ("Miniconda3-py314_26.9.4-1-Linux-x86_64.sh", "d" * 64)
        self.indexes[conda.MINICONDA_REPO] = index(
            older_intel, *py313, py314, py313[0],
            ("Miniconda3-latest-Linux-x86_64.sh", "e" * 64),
            ("Miniconda3-py313t_26.9.4-1-Linux-x86_64.sh", "f" * 64),
            ("Miniconda3-py313_26.9.4-1-Windows-x86_64.exe", "f" * 64),
            ("Miniconda3-py313_26.9.4-1-MacOSX-arm64.pkg", "f" * 64),
            ("Anaconda3-2026.07-0-Linux-x86_64.sh", "a" * 64),
        )
        self.assertEqual(self.run_cli("--flavor", "miniconda"), "25.7.0-2, 26.9.4-1\n")
        self.get.assert_called_once_with(conda.MINICONDA_REPO, timeout=30)
        expected = {
            "miniconda3-3.13-25.7.0-2": ("py313", [older_intel]),
            "miniconda3-3.13-26.9.4-1": ("py313", py313),
            "miniconda3-3.14-26.9.4-1": ("py314", [py314]),
        }
        self.assertCountEqual([p.name for p in self.out.iterdir()], expected)
        for definition, (tag, installers) in expected.items():
            with self.subTest(definition=definition):
                lines = (self.out / definition).read_text().splitlines()
                actual = [line.strip() for line in lines if line.strip().startswith("install_script ")]
                self.assertCountEqual(actual, [
                    f'install_script "{filename[:-3]}" "{conda.MINICONDA_REPO}/{filename}#{digest}" '
                    f'"miniconda" verify_{tag}' for filename, digest in installers
                ])
        self.assertEqual(self.run_cli("--flavor", "miniconda"), "")

    def test_preview_and_new_builds_preserve_existing_definitions(self):
        existing = self.out / "miniconda3-3.13-26.9.4-1"
        existing.write_text("locally maintained\n")
        self.indexes[conda.MINICONDA_REPO] = index(
            ("Miniconda3-py313_26.9.4-10-Linux-x86_64.sh", "1" * 64),
            ("Miniconda3-py313_26.9.4-1-Linux-x86_64.sh", "2" * 64),
            ("Miniconda3-py314_26.9.4-1-Linux-x86_64.sh", "3" * 64),
            ("Miniconda3-py313_26.9.4-2-Linux-x86_64.sh", "4" * 64))
        self.assertIn("Would write spec", self.run_cli("--flavor", "miniconda", "--dry-run"))
        self.assertEqual(list(self.out.iterdir()), [existing])
        self.assertEqual(self.run_cli("--flavor", "miniconda"), "26.9.4-1, 26.9.4-2, 26.9.4-10\n")
        self.assertEqual(existing.read_text(), "locally maintained\n")

    def test_default_still_updates_both_indexes_and_skips_old_hotfixes(self):
        self.indexes[conda.MINICONDA_REPO] = index(
            ("Miniconda2-4.7.12-Linux-x86_64.sh", "1" * 64),
            ("Miniconda3-4.3.30-Linux-x86_64.sh", "2" * 64),
            ("Miniconda3-4.7.12.1-Linux-x86_64.sh", "3" * 64))
        self.indexes[conda.ANACONDA_REPO] = index(("Anaconda3-2026.07-0-Linux-x86_64.sh", "4" * 64))
        self.assertEqual(self.run_cli(), "")
        self.assertEqual(self.get.call_args_list, [call(conda.MINICONDA_REPO, timeout=30),
                                                  call(conda.ANACONDA_REPO, timeout=30)])
        self.assertEqual(sorted(p.name for p in self.out.iterdir()), ["anaconda3-2026.07-0", "miniconda2-4.7.12"])
        self.assertIn("verify_py27", (self.out / "miniconda2-4.7.12").read_text())
        self.assertIn("verify_py314", (self.out / "anaconda3-2026.07-0").read_text())

    def test_single_anaconda_index_uses_column_names(self):
        filename = "Anaconda3-2026.07-0-Linux-x86_64.sh"
        self.indexes[conda.ANACONDA_REPO] = HTML(html=(
            "<table><tr><th>SHA256</th><th>Filename</th></tr>"
            f"<tr><td>{'A' * 64}</td><td>{filename}</td></tr></table>"
        ))
        self.assertEqual(self.run_cli("--flavor", "anaconda"), "2026.07-0\n")
        self.get.assert_called_once_with(conda.ANACONDA_REPO, timeout=30)
        script = (self.out / "anaconda3-2026.07-0").read_text()
        self.assertIn(f"{conda.ANACONDA_REPO}/{filename}#{'a' * 64}", script)

    def test_invalid_index_or_checksums_do_not_publish_a_partial_batch(self):
        filename = "Miniconda3-py313_26.9.4-1-Linux-x86_64.sh"
        valid = (filename, "a" * 64)
        cases = (
            (HTML(html="<p>Index unavailable</p>"), "Missing Filename or SHA256"),
            (index(), "No versioned miniconda installers"),
            (HTML(html=f"<table><tr><th>Filename</th><th>SHA256</th></tr>"
                       f"<tr><td>{filename}</td></tr></table>"), "Incomplete installer row"),
            (index(valid, (filename.replace("py313", "py314"), "incomplete")), "Invalid SHA256"),
            (index(valid, (filename, "b" * 64)), "Conflicting SHA256"),
        )
        for page, error in cases:
            with self.subTest(error=error):
                self.indexes[conda.MINICONDA_REPO] = page
                with self.assertRaisesRegex(ValueError, error):
                    self.run_cli("--flavor", "miniconda")
                self.assertEqual(list(self.out.iterdir()), [])

    def test_http_failure_is_reported(self):
        response = Mock()
        response.raise_for_status.side_effect = HTTPError("unavailable")
        self.get.side_effect = None
        self.get.return_value = response
        with self.assertRaises(HTTPError):
            self.run_cli("--flavor", "miniconda")
        self.assertEqual(list(self.out.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
