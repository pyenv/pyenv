"""Run with python -m unittest test_add_cpython in this directory."""
import io
import pathlib
import subprocess
import sys
import tempfile
import unittest
from contextlib import ExitStack
from unittest.mock import patch

import requests
from packaging.version import Version

import add_cpython

VERSION = Version("3.14.11")
TARBALLS = {
    "https://www.python.org/ftp/python/3.14.11/Python-3.14.11.tar.xz":
        "700b6544c39dab58dcde2d9358e77a3408995aa1bf9fa6eb51105432fe4e6335",
    "https://mirror.example.org/Python-3.14.11.tgz":
        "f5ef0f2eee3292c1f4bc08318f5325fa1fbb050d1f1182ec44f261492281a1c4",
}
PACKAGES = [
    f'install_package "Python-{VERSION}" "{url}#{digest}" standard verify_py314 ensurepip\n'
    for url, digest in TARBALLS.items()
]
READLINE = 'install_package "readline-8.3" "https://ftpmirror.gnu.org/readline/readline-8.3.tar.gz" mac_readline'


class SigstoreTests(unittest.TestCase):
    bundle_content = None

    def setUp(self):
        self.stack = ExitStack()
        self.addCleanup(self.stack.close)
        self.out_dir = pathlib.Path(self.stack.enter_context(tempfile.TemporaryDirectory()))
        self.stack.enter_context(patch.object(add_cpython, "OUT_DIR", self.out_dir))
        self.send = self.stack.enter_context(patch.object(requests.Session, "send", side_effect=self.bundle))
        self.check_call = self.stack.enter_context(patch.object(subprocess, "check_call"))

    def bundle(self, request, **kwargs):
        self.assertTrue(kwargs["stream"])
        response = requests.Response()
        response.status_code = 200
        response.url = request.url
        response.raw = io.BytesIO(self.bundle_content or request.url.encode())
        return response

    def test_every_tarball_is_verified(self):
        verified = []

        def check(cmd, *, timeout):
            self.assertEqual(timeout, 120)
            self.assertEqual(cmd[cmd.index("--cert-identity") + 1], "hugo@python.org")
            self.assertEqual(cmd[cmd.index("--cert-oidc-issuer") + 1], "https://github.com/login/oauth")
            bundle = cmd[cmd.index("--bundle") + 1]
            verified.append((bundle.read_text(), cmd[-1]))

        self.check_call.side_effect = check
        add_cpython.verify_definition(VERSION, [READLINE, *PACKAGES])
        self.assertEqual(verified, [(url + ".sigstore", "sha256:" + sha) for url, sha in TARBALLS.items()])

    def test_bad_signature_stops_verification(self):
        (self.out_dir / str(VERSION)).write_text("".join(PACKAGES))
        self.check_call.side_effect = [None, subprocess.CalledProcessError(1, "sigstore")]
        with patch.object(sys, "argv", ["add_cpython.py", "--verify", str(VERSION)]):
            with self.assertRaises(subprocess.CalledProcessError):
                add_cpython.main()

    def test_bad_signature_prevents_writing_a_new_definition(self):
        previous = Version("3.14.10")
        (self.out_dir / str(previous)).write_text("".join(PACKAGES).replace(str(VERSION), str(previous)))
        directory = self.stack.enter_context(patch.object(add_cpython, "VersionDirectory", create=True))
        directory.available[VERSION].downloads = [
            add_cpython._CPythonAvailableVersionDownloadInfo(ext, f"Python-{VERSION}", url)
            for ext, url in zip(("tar.xz", "tgz"), TARBALLS)
        ]
        self.stack.enter_context(patch.object(add_cpython.Url, "sha256_url", side_effect=TARBALLS.values()))
        self.check_call.side_effect = [None, subprocess.CalledProcessError(1, "sigstore")]
        with self.assertRaises(subprocess.CalledProcessError):
            add_cpython.adapt_script(VERSION, previous)
        self.assertFalse((self.out_dir / str(VERSION)).exists())

    def test_failed_download_is_not_hashed(self):
        previous = Version("3.14.10")
        readline_url = "https://mirror.example.org/gnu/readline/readline-8.3.tar.gz"
        (self.out_dir / str(previous)).write_text(
            READLINE + "\n" + "".join(PACKAGES).replace(str(VERSION), str(previous)))
        directory = self.stack.enter_context(patch.object(add_cpython, "VersionDirectory", create=True))
        directory.available[VERSION].downloads = [
            add_cpython._CPythonAvailableVersionDownloadInfo(ext, f"Python-{VERSION}", url)
            for ext, url in zip(("tar.xz", "tgz"), TARBALLS)
        ]
        directory.readline = add_cpython.ReadlineVersionsDirectory()
        directory.session = requests.Session()
        self.stack.enter_context(patch.object(add_cpython.DownloadPage, "enum_download_entries",
                                              return_value=[("readline-8.3.tar.gz", readline_url)]))

        def not_found(request, **kwargs):
            response = self.bundle(request, **kwargs)
            if request.url == readline_url:
                response.status_code = 404
            return response

        self.send.side_effect = not_found
        with self.assertRaises(requests.HTTPError):
            add_cpython.adapt_script(VERSION, previous)
        self.assertFalse((self.out_dir / str(VERSION)).exists())

    def test_oversized_bundle(self):
        self.bundle_content = b"x" * (1024 * 1024 + 1)
        with self.assertRaisesRegex(ValueError, "exceeds"):
            add_cpython.verify_definition(VERSION, PACKAGES)
        self.check_call.assert_not_called()

    def test_unsigned_releases_are_skipped(self):
        # Python 3.4.10 uses a shell variable instead of a literal URL.
        add_cpython.verify_definition(Version("3.4.10"), [
            'install_package "Python-3.4.10" "$src" standard verify_py34 ensurepip'
        ])
        add_cpython.verify_definition(Version("3.10.6"), [PACKAGES[0].replace("3.14.11", "3.10.6")])
        self.send.assert_not_called()

    def test_series_without_release_manager(self):
        with self.assertRaises(KeyError):
            add_cpython.verify_definition(Version("3.18.0a1"), [PACKAGES[0].replace("3.14.11", "3.18.0a1")])

    def test_wrong_package_version(self):
        with self.assertRaisesRegex(ValueError, "Python-3.14.10"):
            add_cpython.verify_definition(VERSION, [PACKAGES[0].replace("3.14.11", "3.14.10")])

    def test_one_unrecognized_branch_fails_the_definition(self):
        with self.assertRaisesRegex(ValueError, "Unrecognized Python package"):
            add_cpython.verify_definition(VERSION, [PACKAGES[0], PACKAGES[1].replace("verify_py314", "unknown")])

    def test_not_a_release_script(self):
        with self.assertRaisesRegex(ValueError, "not a CPython release script"):
            add_cpython.verify_definition(VERSION, [READLINE])
