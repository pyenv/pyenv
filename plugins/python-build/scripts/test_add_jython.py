"""Run with python -m unittest test_add_jython in this directory."""
import argparse
import io
import json
import pathlib
import tempfile
import unittest
from contextlib import ExitStack, redirect_stdout
from unittest.mock import patch

import requests

import add_jython

SHA256 = "71e83782279f61ab03d0b498921093b8e1ae7e2e450206dba614c7cd34c2d340"


def release(version, *, installer=True, digest="sha256:" + SHA256, draft=False, prerelease=False):
    name = f"jython-installer-{version}.jar"
    asset = {"name": name, "digest": digest, "browser_download_url": f"https://example.org/{name}"}
    return {
        "tag_name": f"v{version}", "draft": draft, "prerelease": prerelease,
        "assets": [asset] if installer else [],
    }


class AddJythonTests(unittest.TestCase):
    def setUp(self):
        self.stack = ExitStack()
        self.addCleanup(self.stack.close)
        self.out_dir = pathlib.Path(self.stack.enter_context(tempfile.TemporaryDirectory()))
        self.stack.enter_context(patch.object(add_jython, "OUT_DIR", self.out_dir))
        self.stack.enter_context(patch.object(requests.Session, "send", side_effect=self.list_releases))

    def list_releases(self, request, **kwargs):
        response = requests.Response()
        response.status_code = 200
        response.raw = io.BytesIO(json.dumps(self.releases).encode())
        return response

    def run_main(self, dry_run=False):
        with patch.object(add_jython, "args", argparse.Namespace(dry_run=dry_run)), \
                redirect_stdout(io.StringIO()) as stdout:
            return add_jython.main(), stdout.getvalue()

    def added(self):
        return sorted(path.name for path in self.out_dir.iterdir())

    def test_only_new_releases_are_added(self):
        (self.out_dir / "jython-2.7.4").write_text("existing\n")
        self.releases = [
            release("2.7.8", draft=True),
            release("2.7.7", installer=False),
            release("2.7.6"),
            release("2.7.6rc1", prerelease=True),
            release("2.7.5"),
            release("2.7.4"),
        ]
        self.assertEqual(self.run_main(), (0, "2.7.5\n2.7.6\n"))
        self.assertEqual(self.added(), ["jython-2.7.4", "jython-2.7.5", "jython-2.7.6"])
        self.assertEqual((self.out_dir / "jython-2.7.4").read_text(), "existing\n")
        self.assertIn(f' "https://example.org/jython-installer-2.7.6.jar#{SHA256}" ',
                      (self.out_dir / "jython-2.7.6").read_text())
        self.assertEqual(self.run_main(), (1, ""))

    def test_dry_run_writes_nothing(self):
        self.releases = [release("2.7.6")]
        status, output = self.run_main(dry_run=True)
        self.assertEqual(status, 0)
        self.assertIn('install_jar "jython-2.7.6" ', output)
        self.assertEqual(self.added(), [])

    def test_missing_checksum(self):
        self.releases = [release("2.7.7", digest=None), release("2.7.6")]
        with self.assertRaisesRegex(ValueError, "jython-installer-2.7.7.jar"):
            self.run_main()
        self.assertEqual(self.added(), [])
