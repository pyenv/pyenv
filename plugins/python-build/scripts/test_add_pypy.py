import io
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

from requests import HTTPError
from requests_html import HTML

import add_pypy


ARCHES = ("aarch64", "linux32", "linux64", "macos_arm64", "macos_x86_64", "src")
TAG_SHA = "abcdef0123" * 4


def block(python="3.12", version="8.1.1", ext="gz", arches=ARCHES):
    lines = [f"{i:064x}  pypy{python}-v{version}-{arch}.tar.{ext}"
             for i, arch in enumerate(arches, 1)]
    return "<pre class='literal-block'>" + "\n".join(lines) + "</pre>"


def page(*blocks):
    return HTML(html="<html><body>" + "\n".join(blocks) + "</body></html>")


class AddPyPyTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.out = Path(temp.name)

    @patch("add_pypy.subprocess.check_output", return_value=TAG_SHA + "\trefs/tags/test\n")
    def test_new_release_and_repeat(self, ls_remote):
        upstream = page(block("3.12"), block("2.7"), block(version="8.2.0rc1"))
        self.assertEqual(add_pypy.generate(upstream, self.out), ["8.1.1"])
        self.assertEqual({p.name for p in self.out.iterdir()},
                         {"pypy3.12-8.1.1", "pypy3.12-8.1.1-src",
                          "pypy2.7-8.1.1", "pypy2.7-8.1.1-src"})
        binary = (self.out / "pypy3.12-8.1.1").read_text()
        for digest, arch in enumerate(("aarch64", "linux32", "linux64", "osarm64", "osx64"), 1):
            with self.subTest(arch=arch):
                self.assertIn(f"{arch}_archive='tar.gz#{digest:064x}'", binary)
        for python, ensurepip in (("3.12", "ensurepip"), ("2.7", "ensurepip_lt21")):
            src = (self.out / f"pypy{python}-8.1.1-src").read_text()
            self.assertIn(f"sha={TAG_SHA}", src)
            self.assertIn("require_openssl3", src)
            self.assertIn("tcl-tk tcl-tk@8", src)
            self.assertIn(f"'{ensurepip}'", src)
            ls_remote.assert_any_call(
                ["git", "ls-remote", "--exit-code", "--refs", add_pypy.PYPY_GIT,
                 f"refs/tags/release-pypy{python}-v8.1.1"], text=True, timeout=30)

        ls_remote.reset_mock()
        self.assertEqual(add_pypy.generate(upstream, self.out), [])
        ls_remote.assert_not_called()

    def test_existing_source_is_preserved_when_only_the_binary_is_missing(self):
        source = self.out / "pypy3.12-8.1.1-src"
        source.write_text("existing source\n")
        upstream = page(block(ext="gz"), block(ext="bz2", arches=("linux64",)))
        output = io.StringIO()
        with redirect_stdout(output):
            self.assertEqual(add_pypy.generate(upstream, self.out, dry_run=True), ["8.1.1"])
        self.assertIn(f"linux64_archive='tar.bz2#{1:064x}'", output.getvalue())
        self.assertIn(f"osarm64_archive='tar.gz#{4:064x}'", output.getvalue())
        self.assertEqual(list(self.out.iterdir()), [source])
        self.assertEqual(add_pypy.generate(upstream, self.out), ["8.1.1"])
        self.assertEqual(source.read_text(), "existing source\n")

    def test_invalid_checksum_data_does_not_write_definitions(self):
        with self.assertRaisesRegex(ValueError, "No stable PyPy releases"):
            add_pypy.generate(page(), self.out)
        with self.assertRaisesRegex(ValueError, "Missing aarch64 checksum"):
            add_pypy.generate(page(block(arches=("src", "linux64"))), self.out)
        conflicting = block().replace(f"{3:064x} ", f"{9:064x} ", 1)
        with self.assertRaisesRegex(ValueError, "Conflicting checksums"):
            add_pypy.generate(page(block(), conflicting), self.out)
        self.assertEqual(list(self.out.iterdir()), [])

    @patch("add_pypy.subprocess.check_output", return_value=TAG_SHA + "\trefs/tags/test\n")
    def test_source_only_keeps_the_dependencies_for_each_release(self, _ls_remote):
        for version, openssl, tcl9 in (("7.3.17", "prefer_openssl11", False),
                                       ("7.3.18", "require_openssl3", False),
                                       ("7.3.21", "require_openssl3", True)):
            with self.subTest(version=version):
                binary = self.out / f"pypy3.11-{version}"
                binary.write_text("existing binary\n")
                add_pypy.generate(page(block("3.11", version)), self.out)
                src = (self.out / (binary.name + "-src")).read_text()
                self.assertIn(openssl, src)
                self.assertEqual("tcl-tk tcl-tk@8" in src, tcl9)
                self.assertEqual(binary.read_text(), "existing binary\n")

    def test_missing_tag_does_not_write_half_a_release(self):
        with patch("add_pypy.subprocess.check_output", side_effect=subprocess.CalledProcessError(2, "git")):
            with self.assertRaises(subprocess.CalledProcessError):
                add_pypy.generate(page(block()), self.out)
        self.assertEqual(list(self.out.iterdir()), [])

    def test_http_error_is_reported(self):
        with patch("add_pypy.HTMLSession") as session, patch.object(sys, "argv", ["add_pypy.py"]):
            get = session.return_value.__enter__.return_value.get
            get.return_value.raise_for_status.side_effect = HTTPError("upstream unavailable")
            with self.assertRaises(HTTPError):
                add_pypy.main()
            get.assert_called_once_with(add_pypy.PYPY_CHECKSUMS, timeout=30)

    def test_updating_the_batch_keeps_versions_unique_and_in_release_order(self):
        for ver in ("8.9.0", "8.10.0"):
            for py in ("3.12", "2.7"):
                (self.out / f"pypy{py}-{ver}-src").touch()
        first = block(version="8.9.0")
        next_batch = page(block(version="8.10.0"), first, block("2.7", version="8.10.0"))
        with redirect_stdout(io.StringIO()):
            self.assertEqual(add_pypy.generate(next_batch, self.out, dry_run=True), ["8.9.0", "8.10.0"])
        self.assertEqual(add_pypy.generate(page(first), self.out), ["8.9.0"])
        self.assertEqual(add_pypy.generate(next_batch, self.out), ["8.10.0"])
        self.assertEqual(add_pypy.generate(next_batch, self.out), [])


if __name__ == "__main__":
    unittest.main()
