"""Run with python -m unittest test_add_cpython in this directory."""
import io
import json
import os
import pathlib
import re
import shutil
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


def _openssl_release(version, *, tag_name=None, draft=False, prerelease=False):
    tag = tag_name or f"openssl-{version}"
    tarball = f"openssl-{version}.tar.gz"
    base = f"https://github.com/openssl/openssl/releases/download/{tag}"
    return {
        "tag_name": tag,
        "draft": draft,
        "prerelease": prerelease,
        "assets": [
            {"browser_download_url": f"{base}/{tarball}"},
            {"browser_download_url": f"{base}/{tarball}.sha256"},
        ],
    }


class OpenSSLTests(unittest.TestCase):
    API_URL = "https://api.github.com/repos/openssl/openssl/releases?per_page=100"
    PAGE2_URL = "https://api.github.com/repositories/7634677/releases?per_page=100&page=2"
    SHA256 = "a" * 64

    def setUp(self):
        self.stack = ExitStack()
        self.addCleanup(self.stack.close)
        env = os.environ.copy()
        env.pop("GITHUB_TOKEN", None)
        self.stack.enter_context(patch.dict(os.environ, env, clear=True))
        self.requests = []
        self.pages = {}
        self.shasums = {}
        self.send = self.stack.enter_context(
            patch.object(requests.Session, "send", side_effect=self.dispatch)
        )

    def dispatch(self, request, **kwargs):
        self.requests.append(request)
        response = requests.Response()
        response.status_code = 200
        response.url = request.url
        response.encoding = "utf-8"
        if request.url in self.pages:
            releases, next_url = self.pages[request.url]
            response.raw = io.BytesIO(json.dumps(releases).encode())
            if next_url:
                response.headers["Link"] = f'<{next_url}>; rel="next"'
            return response
        if request.url in self.shasums:
            response.raw = io.BytesIO(self.shasums[request.url].encode())
            return response
        response.status_code = 404
        response.raw = io.BytesIO(b"not found")
        return response

    def register_shasum(self, version, sha256=SHA256, *, tag_name=None):
        tag = tag_name or f"openssl-{version}"
        tarball = f"openssl-{version}.tar.gz"
        url = f"https://github.com/openssl/openssl/releases/download/{tag}/{tarball}.sha256"
        self.shasums[url] = f"{sha256}  {tarball}\n"
        return url

    def test_picks_highest_version_on_first_page_without_paginating(self):
        self.pages = {
            self.API_URL: (
                [
                    _openssl_release("4.0.4"),
                    _openssl_release("3.5.10"),
                    _openssl_release("4.1.1"),
                    _openssl_release("3.6.5"),
                    _openssl_release("3.5.9"),
                ],
                self.PAGE2_URL,
            ),
            self.PAGE2_URL: (
                [
                    _openssl_release("3.9.9"),
                ],
                None,
            ),
        }
        sha_365 = "3" * 64
        sha_411 = "4" * 64
        self.register_shasum("3.6.5", sha_365)
        self.register_shasum("4.1.1", sha_411)

        directory = add_cpython.OpenSSLVersionsDirectory()
        release_3 = directory.get_store_latest_release(Version("3.6.5"))
        self.assertEqual(release_3.version, Version("3.6.5"))
        self.assertEqual(release_3.package_name, "openssl-3.6.5")
        self.assertEqual(release_3.hash, sha_365)
        self.assertEqual(
            release_3.url,
            "https://github.com/openssl/openssl/releases/download/openssl-3.6.5/openssl-3.6.5.tar.gz",
        )
        self.assertEqual([r.url for r in self.requests[:1]], [self.API_URL])
        self.assertNotIn(self.PAGE2_URL, [r.url for r in self.requests])

        # Second lookup for the same series uses cached releases and cached shasum.
        request_count = len(self.requests)
        self.assertEqual(directory.get_store_latest_release(Version("3.5.9")), release_3)
        self.assertEqual(len(self.requests), request_count)

        # Lookup for OpenSSL 4 reuses the cached first page without another API call.
        release_4 = directory.get_store_latest_release(Version("4.0.3"))
        self.assertEqual(release_4.version, Version("4.1.1"))
        self.assertEqual(release_4.package_name, "openssl-4.1.1")
        self.assertEqual(release_4.hash, sha_411)
        self.assertEqual(
            [r.url for r in self.requests if r.url == self.API_URL],
            [self.API_URL],
        )

    def test_does_not_downgrade_minor_or_patch_when_only_older_releases_present(self):
        self.pages = {
            self.API_URL: (
                [
                    _openssl_release("4.0.4"),
                    _openssl_release("3.5.10"),
                    _openssl_release("3.6.4"),
                ],
                self.PAGE2_URL,
            ),
            self.PAGE2_URL: (
                [
                    _openssl_release("3.6.5"),
                ],
                None,
            ),
        }

        directory = add_cpython.OpenSSLVersionsDirectory()
        self.assertIsNone(directory.get_store_latest_release(Version("3.6.5")))
        self.assertIsNone(directory.get_store_latest_release(Version("4.1.1")))
        self.assertEqual([r.url for r in self.requests], [self.API_URL])

    def test_adapt_script_keeps_existing_openssl_when_no_matching_recent_release(self):
        previous = Version("3.13.18")
        new_version = Version("3.13.19")
        existing_openssl = (
            'install_package "openssl-3.6.5" '
            '"https://github.com/openssl/openssl/releases/download/openssl-3.6.5/openssl-3.6.5.tar.gz#'
            + self.SHA256
            + '" mac_openssl --if has_broken_mac_openssl\n'
        )
        out_dir = pathlib.Path(self.stack.enter_context(tempfile.TemporaryDirectory()))
        self.stack.enter_context(patch.object(add_cpython, "OUT_DIR", out_dir))
        self.stack.enter_context(patch.object(add_cpython, "verify_definition"))
        (out_dir / str(previous)).write_text(
            existing_openssl
            + f'install_package "Python-{previous}" '
              f'"https://www.python.org/ftp/python/{previous}/Python-{previous}.tar.xz#{"0" * 64}" '
              f'standard verify_py313 ensurepip\n',
            encoding="utf-8",
        )
        directory = self.stack.enter_context(patch.object(add_cpython, "VersionDirectory", create=True))
        directory.available[new_version].downloads = [
            add_cpython._CPythonAvailableVersionDownloadInfo(
                "tar.xz",
                f"Python-{new_version}",
                f"https://www.python.org/ftp/python/{new_version}/Python-{new_version}.tar.xz",
            )
        ]
        directory.openssl = add_cpython.OpenSSLVersionsDirectory()
        self.stack.enter_context(patch.object(add_cpython.Url, "sha256_url", return_value="1" * 64))
        self.pages = {
            self.API_URL: ([_openssl_release("3.5.10"), _openssl_release("4.1.1")], None),
        }

        result_path = add_cpython.adapt_script(new_version, previous)
        self.assertEqual(result_path, out_dir / str(new_version))
        self.assertIn(existing_openssl, result_path.read_text(encoding="utf-8"))

    def test_adapt_script_upgrades_openssl_within_same_major(self):
        previous = Version("3.13.18")
        new_version = Version("3.13.19")
        existing_openssl = (
            'install_package "openssl-3.5.9" '
            '"https://github.com/openssl/openssl/releases/download/openssl-3.5.9/openssl-3.5.9.tar.gz#'
            + self.SHA256
            + '" mac_openssl --if has_broken_mac_openssl\n'
        )
        out_dir = pathlib.Path(self.stack.enter_context(tempfile.TemporaryDirectory()))
        self.stack.enter_context(patch.object(add_cpython, "OUT_DIR", out_dir))
        self.stack.enter_context(patch.object(add_cpython, "verify_definition"))
        (out_dir / str(previous)).write_text(
            existing_openssl
            + f'install_package "Python-{previous}" '
              f'"https://www.python.org/ftp/python/{previous}/Python-{previous}.tar.xz#{"0" * 64}" '
              f'standard verify_py313 ensurepip\n',
            encoding="utf-8",
        )
        directory = self.stack.enter_context(patch.object(add_cpython, "VersionDirectory", create=True))
        directory.available[new_version].downloads = [
            add_cpython._CPythonAvailableVersionDownloadInfo(
                "tar.xz",
                f"Python-{new_version}",
                f"https://www.python.org/ftp/python/{new_version}/Python-{new_version}.tar.xz",
            )
        ]
        directory.openssl = add_cpython.OpenSSLVersionsDirectory()
        self.stack.enter_context(patch.object(add_cpython.Url, "sha256_url", return_value="1" * 64))
        sha_365 = "b" * 64
        self.pages = {
            self.API_URL: (
                [_openssl_release("4.1.1"), _openssl_release("3.5.10"), _openssl_release("3.6.5")],
                None,
            ),
        }
        self.register_shasum("3.6.5", sha_365)

        result_path = add_cpython.adapt_script(new_version, previous)
        self.assertIn(
            'install_package "openssl-3.6.5" '
            f'"https://github.com/openssl/openssl/releases/download/openssl-3.6.5/openssl-3.6.5.tar.gz#{sha_365}" '
            'mac_openssl --if has_broken_mac_openssl\n',
            result_path.read_text(encoding="utf-8"),
        )

    def test_skips_drafts_prereleases_and_non_semver_tags(self):
        self.pages = {
            self.API_URL: (
                [
                    _openssl_release("3.7.0", draft=True),
                    _openssl_release("3.7.0", prerelease=True),
                    _openssl_release("3.7.0-alpha1", prerelease=True),
                    _openssl_release("3.9.0foo"),
                    _openssl_release("1.1.1w"),
                    _openssl_release("3.6.5"),
                ],
                None,
            ),
        }
        self.register_shasum("3.6.5")

        directory = add_cpython.OpenSSLVersionsDirectory()
        release = directory.get_store_latest_release(Version("3.6.0"))
        self.assertEqual(release.version, Version("3.6.5"))
        self.assertEqual(release.package_name, "openssl-3.6.5")

    def test_github_token_auth_header(self):
        self.pages = {
            self.API_URL: ([_openssl_release("3.5.10"), _openssl_release("3.6.5")], self.PAGE2_URL),
        }
        shasum_url = self.register_shasum("3.6.5")

        # Without GITHUB_TOKEN, no Authorization header is sent.
        add_cpython.OpenSSLVersionsDirectory().get_store_latest_release(Version("3.6.0"))
        api_req, sha_req = self.requests
        self.assertEqual(api_req.url, self.API_URL)
        self.assertNotIn("Authorization", api_req.headers)
        self.assertEqual(sha_req.url, shasum_url)
        self.assertNotIn("Authorization", sha_req.headers)

        # With GITHUB_TOKEN, Authorization is sent to the GitHub API request only.
        self.requests.clear()
        with patch.dict(os.environ, {"GITHUB_TOKEN": "ghp_secret_token"}):
            add_cpython.OpenSSLVersionsDirectory().get_store_latest_release(Version("3.6.0"))
        api_req, sha_req = self.requests
        self.assertEqual(api_req.url, self.API_URL)
        self.assertEqual(api_req.headers.get("Authorization"), "Bearer ghp_secret_token")
        self.assertEqual(sha_req.url, shasum_url)
        self.assertNotIn("Authorization", sha_req.headers)

    def test_empty_page_returns_none_without_paginating(self):
        self.pages = {self.API_URL: ([], self.PAGE2_URL)}
        self.assertIsNone(
            add_cpython.OpenSSLVersionsDirectory().get_store_latest_release(Version("3.6.5"))
        )
        self.assertEqual([r.url for r in self.requests], [self.API_URL])


class AvailableVersionsTests(unittest.TestCase):
    def test_empty_staging_directory_is_skipped(self):
        directory = add_cpython.CPythonAvailableVersionsDirectory(requests.Session())
        staging = Version("3.15.0")
        ready = Version("3.14.12")
        staging_url = "https://www.python.org/ftp/python/3.15.0/"
        ready_url = "https://www.python.org/ftp/python/3.14.12/"
        directory.append(add_cpython._CPythonAvailableVersionInfo(staging, staging_url))
        directory.append(add_cpython._CPythonAvailableVersionInfo(ready, ready_url))

        entries = {
            staging_url: [],
            ready_url: [
                ("Python-3.14.12.tar.xz", f"{ready_url}Python-3.14.12.tar.xz"),
                ("Python-3.14.12.tgz", f"{ready_url}Python-3.14.12.tgz"),
            ],
        }
        with patch.object(
            add_cpython.DownloadPage,
            "enum_download_entries",
            side_effect=lambda url, *args, **kwargs: iter(entries[url]),
        ):
            with self.assertLogs(add_cpython.logger, level="WARNING") as logs:
                directory.get_store_available_source_downloads(staging, refine_mode=True)
            directory.get_store_available_source_downloads(ready, refine_mode=True)

        self.assertNotIn(staging, directory)
        self.assertIn(ready, directory)
        self.assertEqual(set(directory[ready].downloads.keys()), {"tar.xz", "tgz"})
        self.assertTrue(any("3.15.0" in msg for msg in logs.output))

    def test_prerelease_directory_refines_to_latest(self):
        directory = add_cpython.CPythonAvailableVersionsDirectory(requests.Session())
        release = Version("3.16.0")
        url = "https://www.python.org/ftp/python/3.16.0/"
        directory.append(add_cpython._CPythonAvailableVersionInfo(release, url))

        with patch.object(
            add_cpython.DownloadPage,
            "enum_download_entries",
            return_value=iter([
                ("Python-3.16.0a1.tar.xz", f"{url}Python-3.16.0a1.tar.xz"),
                ("Python-3.16.0a2.tar.xz", f"{url}Python-3.16.0a2.tar.xz"),
            ]),
        ):
            directory.get_store_available_source_downloads(release, refine_mode=True)

        self.assertNotIn(release, directory)
        self.assertIn(Version("3.16.0a2"), directory)


class ExistingScriptsTests(unittest.TestCase):
    def setUp(self):
        self.stack = ExitStack()
        self.addCleanup(self.stack.close)
        self.out_dir = pathlib.Path(self.stack.enter_context(tempfile.TemporaryDirectory()))
        self.stack.enter_context(patch.object(add_cpython, "OUT_DIR", self.out_dir))

    def test_multi_digit_prereleases_and_literal_dot(self):
        for name in (
            "3.16.0a9",
            "3.16.0a10",
            "3.16.0a10t",
            "3.15.0b10",
            "3.15.0b10t",
            "3.16.0rc10",
            "3.16.0rc10t",
            "3.16x0",
            "3.16-dev",
            "3.16t-dev",
        ):
            (self.out_dir / name).write_text("# stub\n", encoding="utf-8")

        directory = add_cpython.CPythonExistingScriptsDirectory()
        with patch.object(add_cpython.logger, "error") as log_error:
            directory.populate()

        log_error.assert_not_called()
        self.assertEqual(
            set(directory.keys()),
            {
                Version("3.16.0a9"),
                Version("3.16.0a10"),
                Version("3.15.0b10"),
                Version("3.16.0rc10"),
            },
        )
        self.assertEqual(
            directory.pick_previous_version(Version("3.16.0a11")).version,
            Version("3.16.0a10"),
        )
        t_match = re.match(directory._filename_pattern, "3.16.0a10t")
        self.assertIsNotNone(t_match)
        self.assertEqual(t_match.group(5), "t")
        self.assertIsNone(re.match(directory._filename_pattern, "3.16x0"))


class PatchHandlingTests(unittest.TestCase):
    def setUp(self):
        self.stack = ExitStack()
        self.addCleanup(self.stack.close)
        self.out_dir = pathlib.Path(self.stack.enter_context(tempfile.TemporaryDirectory()))
        self.stack.enter_context(patch.object(add_cpython, "OUT_DIR", self.out_dir))

    def test_dependency_only_patch_directory_copy(self):
        dep_patch = self.out_dir / "patches" / "3.12.15" / "openssl-3.6.5" / "fix.patch"
        dep_patch.parent.mkdir(parents=True)
        dep_patch.write_text("patch-content\n", encoding="utf-8")

        add_cpython.handle_version_patches(
            Version("3.12.16"), Version("3.12.15"), is_prerelease_upgrade=False
        )

        copied = self.out_dir / "patches" / "3.12.16" / "openssl-3.6.5" / "fix.patch"
        self.assertEqual(copied.read_text(encoding="utf-8"), "patch-content\n")
        self.assertFalse((self.out_dir / "patches" / "3.12.16" / "Python-3.12.16").exists())

    def test_dependency_only_patch_directory_prerelease_upgrade(self):
        dep_patch = self.out_dir / "patches" / "3.12.16rc1" / "openssl-3.6.5" / "fix.patch"
        dep_patch.parent.mkdir(parents=True)
        dep_patch.write_text("patch-content\n", encoding="utf-8")

        calls = []

        def fake_git_mv(cmd):
            calls.append(cmd)
            self.assertEqual(cmd[:4], ("git", "-C", self.out_dir, "mv"))
            shutil.move(str(self.out_dir / cmd[4]), str(self.out_dir / cmd[5]))

        with patch.object(subprocess, "check_call", side_effect=fake_git_mv):
            add_cpython.handle_version_patches(
                Version("3.12.16"), Version("3.12.16rc1"), is_prerelease_upgrade=True
            )

        self.assertEqual(
            calls,
            [("git", "-C", self.out_dir, "mv", "patches/3.12.16rc1", "patches/3.12.16")],
        )
        moved = self.out_dir / "patches" / "3.12.16" / "openssl-3.6.5" / "fix.patch"
        self.assertEqual(moved.read_text(encoding="utf-8"), "patch-content\n")

    def test_python_and_dependency_patch_directory_copy(self):
        py_patch = self.out_dir / "patches" / "3.12.15" / "Python-3.12.15" / "py.patch"
        dep_patch = self.out_dir / "patches" / "3.12.15" / "openssl-3.6.5" / "fix.patch"
        py_patch.parent.mkdir(parents=True)
        dep_patch.parent.mkdir(parents=True)
        py_patch.write_text("py-patch\n", encoding="utf-8")
        dep_patch.write_text("dep-patch\n", encoding="utf-8")

        add_cpython.handle_version_patches(
            Version("3.12.16"), Version("3.12.15"), is_prerelease_upgrade=False
        )

        self.assertEqual(
            (self.out_dir / "patches" / "3.12.16" / "Python-3.12.16" / "py.patch").read_text(encoding="utf-8"),
            "py-patch\n",
        )
        self.assertEqual(
            (self.out_dir / "patches" / "3.12.16" / "openssl-3.6.5" / "fix.patch").read_text(encoding="utf-8"),
            "dep-patch\n",
        )
        self.assertFalse((self.out_dir / "patches" / "3.12.16" / "Python-3.12.15").exists())
