"""Unit tests for CPython Sigstore verification in add_cpython."""

import json
import os
import pathlib
import subprocess
import sys
import tempfile
import types
import unittest
import unittest.mock

import packaging.version
import requests

SCRIPTS_DIR = pathlib.Path(__file__).resolve().parent
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import add_cpython

VALID_SHA_XZ = "700b6544c39dab58dcde2d9358e77a3408995aa1bf9fa6eb51105432fe4e6335"
VALID_SHA_TGZ = "f5ef0f2eee3292c1f4bc08318f5325fa1fbb050d1f1182ec44f261492281a1c4"
SAMPLE_DEF_3_14_11 = f"""\
prefer_openssl3_to_4
install_package "openssl-4.1.1" "https://github.com/openssl/openssl/releases/download/openssl-4.1.1/openssl-4.1.1.tar.gz#cb6a1080edd2f71fd0cf785d57df479fe67998aa166151f407cb50e50db8fc62" mac_openssl --if has_broken_mac_openssl
install_package "readline-8.3" "https://ftpmirror.gnu.org/readline/readline-8.3.tar.gz#fe5383204467828cd495ee8d1d3c037a7eba1389c22bc6a041f627976f9061cc" mac_readline --if has_broken_mac_readline
if has_tar_xz_support; then
    install_package "Python-3.14.11" "https://www.python.org/ftp/python/3.14.11/Python-3.14.11.tar.xz#{VALID_SHA_XZ}" standard verify_py314 copy_python_gdb ensurepip
else
    install_package "Python-3.14.11" "https://mirror.example.org/python/Python-3.14.11.tgz#{VALID_SHA_TGZ}" standard verify_py314 copy_python_gdb ensurepip
fi
"""


class FakeResponse:
    def __init__(self, status_code=200, body=b'{"mediaType":"bundle"}'):
        self.status_code = status_code
        self._body = body

    def raise_for_status(self):
        if self.status_code >= 400:
            raise requests.HTTPError(f"HTTP {self.status_code}", response=self)

    def iter_content(self, chunk_size=8192):
        for i in range(0, len(self._body), chunk_size):
            yield self._body[i : i + chunk_size]

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        pass


class FakeSession:
    def __init__(self, responses):
        self._responses = list(responses)
        self.calls = []

    def get(self, url, **kwargs):
        self.calls.append((url, kwargs))
        item = self._responses.pop(0)
        if isinstance(item, Exception):
            raise item
        return item


class AddCpythonSigstoreTests(unittest.TestCase):
    def test_release_manager_boundaries_and_unknown_series(self):
        cases = [
            ("2.7.18", None),
            ("3.7.13", None),
            ("3.7.14", ("nad@python.org", "https://github.com/login/oauth")),
            ("3.8.13", None),
            ("3.8.14", ("lukasz@langa.pl", "https://github.com/login/oauth")),
            ("3.9.13", None),
            ("3.9.14", ("lukasz@langa.pl", "https://github.com/login/oauth")),
            ("3.10.6", None),
            ("3.10.7", ("pablogsal@python.org", "https://accounts.google.com")),
            ("3.11.0rc2", None),
            ("3.11.0", ("pablogsal@python.org", "https://accounts.google.com")),
            ("3.12.0a1", ("thomas@python.org", "https://accounts.google.com")),
            ("3.14.11", ("hugo@python.org", "https://github.com/login/oauth")),
            ("3.16.0a2", ("savannah@python.org", "https://github.com/login/oauth")),
            ("3.17.0a1", ("savannah@python.org", "https://github.com/login/oauth")),
        ]
        for ver, expected in cases:
            with self.subTest(version=ver):
                self.assertEqual(
                    add_cpython.get_sigstore_release_manager(packaging.version.Version(ver)),
                    expected,
                )

        for ver in ("3.18.0a1", "4.0.0"):
            with self.subTest(version=ver):
                with self.assertRaisesRegex(add_cpython.SigstoreVerificationError, "SIGSTORE_RELEASE_MANAGERS"):
                    add_cpython.get_sigstore_release_manager(packaging.version.Version(ver))

    def test_verify_definition_checks_both_branches_regardless_of_url_host(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = pathlib.Path(tmp)
            (tmp_path / "3.14.11").write_text(SAMPLE_DEF_3_14_11, encoding="utf-8")
            session = FakeSession([FakeResponse(), FakeResponse()])
            invoked = []

            def fake_run(cmd, **kwargs):
                invoked.append(cmd)
                self.assertEqual(pathlib.Path(cmd[cmd.index("--bundle") + 1]).read_bytes(), b'{"mediaType":"bundle"}')
                return subprocess.CompletedProcess(cmd, 0, stdout="OK\n", stderr="")

            result = add_cpython.verify_definition_sigstore(
                "3.14.11", out_dir=tmp_path, session=session, run_cmd=fake_run
            )
            self.assertEqual(result, "verified")
            self.assertEqual(
                [url for url, _ in session.calls],
                [
                    "https://www.python.org/ftp/python/3.14.11/Python-3.14.11.tar.xz.sigstore",
                    "https://mirror.example.org/python/Python-3.14.11.tgz.sigstore",
                ],
            )
            for cmd, digest in zip(invoked, (VALID_SHA_XZ, VALID_SHA_TGZ)):
                self.assertEqual(cmd[1:5], ["-m", "sigstore", "verify", "identity"])
                self.assertEqual(cmd[cmd.index("--cert-identity") + 1], "hugo@python.org")
                self.assertEqual(cmd[cmd.index("--cert-oidc-issuer") + 1], "https://github.com/login/oauth")
                self.assertEqual(cmd[-1], f"sha256:{digest}")

    def test_verify_definition_handles_thunks_pre_sigstore_and_dev(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = pathlib.Path(tmp)
            (tmp_path / "3.14.11").write_text(SAMPLE_DEF_3_14_11, encoding="utf-8")
            (tmp_path / "3.14.11t").write_text(add_cpython.T_THUNK, encoding="utf-8")
            (tmp_path / "3.10.6").write_text(
                f'install_package "Python-3.10.6" "https://www.python.org/ftp/python/3.10.6/Python-3.10.6.tar.xz#{VALID_SHA_XZ}" standard verify_py310\n',
                encoding="utf-8",
            )
            (tmp_path / "3.14-dev").write_text(
                'install_git "Python-3.14-dev" "https://github.com/python/cpython" 3.14 standard\n',
                encoding="utf-8",
            )
            (tmp_path / "3.14t-dev").write_text(
                'export PYTHON_BUILD_FREE_THREADING=1\nsource "$(dirname "${BASH_SOURCE[0]}")"/3.14-dev\n',
                encoding="utf-8",
            )

            session = FakeSession([FakeResponse(), FakeResponse()])
            cache = set()
            ok = lambda cmd, **kw: subprocess.CompletedProcess(cmd, 0, stdout="OK\n", stderr="")

            self.assertEqual(
                add_cpython.verify_definition_sigstore("3.14.11t", out_dir=tmp_path, session=session, run_cmd=ok, verified_cache=cache),
                "verified",
            )
            self.assertEqual(
                add_cpython.verify_definition_sigstore("3.14.11", out_dir=tmp_path, session=session, run_cmd=ok, verified_cache=cache),
                "cached",
            )
            self.assertEqual(
                add_cpython.verify_definition_sigstore("3.10.6", out_dir=tmp_path, session=session, run_cmd=ok, verified_cache=cache),
                "skipped",
            )
            self.assertEqual(
                add_cpython.verify_definition_sigstore("3.14t-dev", out_dir=tmp_path, session=session, run_cmd=ok, verified_cache=cache),
                "skipped",
            )
            self.assertEqual(len(session.calls), 2)

    def test_verify_errors_and_bundle_download_retries(self):
        url = "https://www.python.org/ftp/python/3.14.11/Python-3.14.11.tar.xz"

        with self.assertRaisesRegex(add_cpython.SigstoreVerificationError, "Invalid SHA256"):
            add_cpython.verify_sigstore_artifact(packaging.version.Version("3.14.11"), url, "deadbeef")

        with self.assertRaisesRegex(add_cpython.SigstoreVerificationError, "digest mismatch"):
            add_cpython.verify_sigstore_artifact(
                packaging.version.Version("3.14.11"), url, VALID_SHA_XZ,
                session=FakeSession([FakeResponse()]),
                run_cmd=lambda cmd, **kw: subprocess.CompletedProcess(cmd, 1, stdout="", stderr="FAIL: digest mismatch"),
            )

        with self.assertRaisesRegex(add_cpython.SigstoreNetworkError, "trust-root network error"):
            add_cpython.verify_sigstore_artifact(
                packaging.version.Version("3.14.11"), url, VALID_SHA_XZ,
                session=FakeSession([FakeResponse()]),
                run_cmd=lambda cmd, **kw: subprocess.CompletedProcess(cmd, 1, stdout="", stderr="TUF ConnectionError"),
            )

        s404 = FakeSession([FakeResponse(status_code=404)])
        with self.assertRaisesRegex(add_cpython.SigstoreNetworkError, "HTTP 404"):
            add_cpython.download_sigstore_bundle(url, session=s404, sleep_fn=lambda _: None)
        self.assertEqual(len(s404.calls), 1)

        s503 = FakeSession([FakeResponse(status_code=503), FakeResponse(status_code=200, body=b"ok")])
        self.assertEqual(add_cpython.download_sigstore_bundle(url, session=s503, sleep_fn=lambda _: None), b"ok")
        self.assertEqual(len(s503.calls), 2)

        sbig = FakeSession([FakeResponse(status_code=200, body=b"x" * (add_cpython.SIGSTORE_MAX_BUNDLE_BYTES + 1))])
        with self.assertRaisesRegex(add_cpython.SigstoreNetworkError, "exceeds"):
            add_cpython.download_sigstore_bundle(url, session=sbig, sleep_fn=lambda _: None)

    def test_verify_cli_exit_codes_preserve_network_status(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = pathlib.Path(tmp)
            (tmp_path / "3.14.11").write_text(SAMPLE_DEF_3_14_11, encoding="utf-8")

            with unittest.mock.patch.object(add_cpython, "OUT_DIR", tmp_path):
                with unittest.mock.patch.dict(os.environ, {"VERSIONS_JSON": json.dumps([""])}):
                    self.assertEqual(add_cpython.main(["--verify", "--versions-json-env", "VERSIONS_JSON"]), 0)

                with unittest.mock.patch.dict(os.environ, {"VERSIONS_JSON": "not-json"}):
                    self.assertEqual(add_cpython.main(["--verify", "--versions-json-env", "VERSIONS_JSON"]), 1)

                for order in (
                    [add_cpython.SigstoreNetworkError("timeout"), add_cpython.SigstoreVerificationError("bad sig")],
                    [add_cpython.SigstoreVerificationError("bad sig"), add_cpython.SigstoreNetworkError("timeout")],
                ):
                    with self.subTest(order=[type(e).__name__ for e in order]):
                        with unittest.mock.patch.dict(os.environ, {"VERSIONS_JSON": json.dumps(["3.14.11", "3.15.3"])}):
                            with unittest.mock.patch.object(add_cpython, "verify_definition_sigstore", side_effect=list(order)):
                                self.assertEqual(
                                    add_cpython.main(["--verify", "--versions-json-env", "VERSIONS_JSON"]), 2
                                )

    def test_adapt_script_skips_failed_version_and_main_returns_2(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = pathlib.Path(tmp)
            (tmp_path / "3.14.10").write_text(
                f'install_package "Python-3.14.10" "https://www.python.org/ftp/python/3.14.10/Python-3.14.10.tar.xz#{VALID_SHA_XZ}" standard verify_py314 ensurepip\n',
                encoding="utf-8",
            )
            v11 = packaging.version.Version("3.14.11")
            v12 = packaging.version.Version("3.14.12")
            dl11 = types.SimpleNamespace(
                extension="tar.xz", package_name="Python-3.14.11",
                url="https://www.python.org/ftp/python/3.14.11/Python-3.14.11.tar.xz",
            )
            dl12 = types.SimpleNamespace(
                extension="tar.xz", package_name="Python-3.14.12",
                url="https://www.python.org/ftp/python/3.14.12/Python-3.14.12.tar.xz",
            )
            fake_vd = types.SimpleNamespace(
                available={v11: types.SimpleNamespace(downloads=[dl11]), v12: types.SimpleNamespace(downloads=[dl12])},
                session=object(),
            )

            with (
                unittest.mock.patch.object(add_cpython, "OUT_DIR", tmp_path),
                unittest.mock.patch.object(add_cpython, "VersionDirectory", fake_vd, create=True),
                unittest.mock.patch.object(add_cpython.Url, "sha256_url", staticmethod(lambda url, session: VALID_SHA_XZ)),
            ):
                with unittest.mock.patch.object(
                    add_cpython, "verify_sigstore_artifact", side_effect=add_cpython.SigstoreVerificationError("bad sig")
                ):
                    self.assertIsNone(add_cpython.adapt_script(v11, packaging.version.Version("3.14.10")))
                self.assertFalse((tmp_path / "3.14.11").exists())

                with unittest.mock.patch.object(add_cpython, "verify_sigstore_artifact", return_value=True):
                    written = add_cpython.adapt_script(v12, packaging.version.Version("3.14.10"))
                self.assertEqual(written, tmp_path / "3.14.12")
                self.assertTrue((tmp_path / "3.14.12").is_file())

            class FakeDir(dict):
                def populate(self):
                    pass

                def get_store_available_source_downloads(self, v, refine=False):
                    pass

            avail = FakeDir({v11: types.SimpleNamespace(), v12: types.SimpleNamespace()})
            exist = FakeDir()
            with (
                unittest.mock.patch.object(add_cpython, "get_pending_versions", lambda: set()),
                unittest.mock.patch.object(
                    add_cpython, "_VersionDirectory",
                    lambda sess: types.SimpleNamespace(existing=exist, available=avail, session=sess),
                ),
                unittest.mock.patch.object(add_cpython.requests_html, "HTMLSession", lambda: object()),
                unittest.mock.patch.object(add_cpython, "add_version", lambda ver: ver == v11),
            ):
                self.assertEqual(add_cpython.main([]), 2)


if __name__ == "__main__":
    unittest.main()
