"""Run with python -m unittest test_add_micropython in this directory."""
import argparse
import io
import json
import pathlib
import tempfile
import unittest
from contextlib import ExitStack, redirect_stdout
from unittest.mock import patch

import requests

import add_micropython

SHA256 = "d925a7c664e79a2bdf3dfcb285ba5e2237041cc35a0bd4ee573b6c5711efeca0"


def release(version, *, archive=True, digest="sha256:" + SHA256, draft=False, prerelease=False):
    name = f"micropython-{version}.tar.xz"
    asset = {"name": name, "digest": digest, "browser_download_url": f"https://example.org/{name}"}
    return {
        "tag_name": f"v{version}", "draft": draft, "prerelease": prerelease,
        "assets": [asset] if archive else [],
    }


class AddMicroPythonTests(unittest.TestCase):
    def setUp(self):
        self.stack = ExitStack()
        self.addCleanup(self.stack.close)
        self.out_dir = pathlib.Path(self.stack.enter_context(tempfile.TemporaryDirectory()))
        self.stack.enter_context(patch.object(add_micropython, "OUT_DIR", self.out_dir))
        self.stack.enter_context(patch.object(requests.Session, "send", side_effect=self.list_releases))

    def list_releases(self, request, **kwargs):
        response = requests.Response()
        response.status_code = 200
        response.raw = io.BytesIO(json.dumps(self.releases).encode())
        return response

    def run_main(self, dry_run=False):
        with patch.object(add_micropython, "args", argparse.Namespace(dry_run=dry_run)), \
                redirect_stdout(io.StringIO()) as stdout:
            return add_micropython.main(), stdout.getvalue()

    def added(self):
        return sorted(path.name for path in self.out_dir.iterdir())

    def test_only_new_releases_are_added(self):
        (self.out_dir / "micropython-1.29.0").write_text("existing\n")
        self.releases = [
            release("1.33.0", draft=True),
            release("1.32.0", prerelease=True),
            release("1.31.1", archive=False),
            release("1.31.0"),
            release("1.30.0"),
            release("1.29.0"),
            release("1.26.1"),
        ]
        self.assertEqual(self.run_main(), (0, "1.30.0\n1.31.0\n"))
        self.assertEqual(self.added(), ["micropython-1.29.0", "micropython-1.30.0", "micropython-1.31.0"])
        self.assertEqual((self.out_dir / "micropython-1.29.0").read_text(), "existing\n")
        self.assertIn(f" https://example.org/micropython-1.31.0.tar.xz#{SHA256} ",
                      (self.out_dir / "micropython-1.31.0").read_text())
        self.assertEqual(self.run_main(), (1, ""))

    def test_dry_run_writes_nothing(self):
        self.releases = [release("1.30.0")]
        status, output = self.run_main(dry_run=True)
        self.assertEqual(status, 0)
        self.assertIn("install_package micropython-1.30.0 ", output)
        self.assertEqual(self.added(), [])

    def test_missing_checksum(self):
        self.releases = [release("1.31.0", digest=None), release("1.30.0")]
        with self.assertRaisesRegex(ValueError, "micropython-1.31.0.tar.xz"):
            self.run_main()
        self.assertEqual(self.added(), [])
