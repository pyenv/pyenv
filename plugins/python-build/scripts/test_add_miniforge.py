import io
import tempfile
import unittest
from contextlib import ExitStack, redirect_stdout
from pathlib import Path
from unittest.mock import Mock, patch

from requests import HTTPError

import add_miniforge as forge


def asset(name):
    return {"name": name, "browser_download_url": "https://downloads.example.org/" + name}


def release(tag, *names, prerelease=False, draft=False):
    return {"tag_name": tag, "prerelease": prerelease, "draft": draft,
            "assets": [asset(name) for name in names]}


def page(releases, next_url=None):
    return Mock(json=Mock(return_value=releases), links={"next": {"url": next_url}} if next_url else {})


class MiniforgeTests(unittest.TestCase):
    def setUp(self):
        stack = ExitStack()
        self.addCleanup(stack.close)
        self.out = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        stack.enter_context(patch.object(forge, "out_dir", self.out))
        session = stack.enter_context(patch.object(forge.requests, "Session"))
        self.get = session.return_value.__enter__.return_value.get
        self.responses = {}
        self.get.side_effect = lambda url, **kwargs: self.responses[url]

    def installers(self, tag, names):
        assets = []
        for filename, sha in names:
            checksum = asset(filename + ".sha256")
            self.responses[checksum["browser_download_url"]] = Mock(text=f"{sha}  ./{filename}\n")
            assets.extend([filename, checksum["name"]])
        return release(tag, *assets)

    def run_cli(self, *args):
        with redirect_stdout(io.StringIO()) as stdout:
            forge.main(args)
        return stdout.getvalue()

    def test_release_uses_only_its_versioned_shell_installers(self):
        tag = "26.9.4-2"
        linux = f"Miniforge3-{tag}-Linux-riscv64.sh"
        mac = f"Miniforge3-{tag}-MacOSX-arm64.sh"
        current = self.installers(tag, [(mac, "a" * 64), (linux, "b" * 64)])
        current["assets"].extend(asset(name) for name in [
            "Miniforge3-Linux-riscv64.sh", f"Miniforge3-{tag}-Windows-x86_64.exe",
            f"Miniforge3-{tag}-MacOSX-arm64.pkg", f"Miniforge-pypy3-{tag}-Linux-x86_64.sh",
            f"Mambaforge-{tag}-Linux-x86_64.sh", "Miniforge3-26.9.4-1-Linux-aarch64.sh",
        ])
        self.responses[forge.RELEASES_URL] = page([current])
        self.assertEqual(self.run_cli(), tag + "\n")
        path = self.out / f"miniforge3-{tag}"
        self.assertEqual(list(self.out.iterdir()), [path])
        script = path.read_text()
        self.assertEqual(script.count("install_script "), 2)
        for platform, filename, sha in [("Linux-riscv64", linux, "b" * 64), ("MacOSX-arm64", mac, "a" * 64)]:
            url = asset(filename)["browser_download_url"]
            self.assertIn(f'"{platform}" )\n  install_script "{filename}" "{url}#{sha}" "miniconda" verify_py314',
                          script)
        self.get.reset_mock()
        self.assertEqual(self.run_cli(), "")
        self.assertEqual(self.get.call_count, 1)

    def test_missing_mambaforge_preserves_existing_miniforge(self):
        tag = "24.9.2-0"
        old = self.out / f"miniforge3-{tag}"
        old.write_text("manually maintained\n")
        filename = f"Mambaforge-{tag}-Linux-x86_64.sh"
        self.responses[forge.RELEASES_URL] = page([self.installers(tag, [(filename, "c" * 64)])])
        self.assertIn("verify_py312", self.run_cli("--dry-run", "--verbose"))
        self.assertEqual(list(self.out.iterdir()), [old])
        self.assertEqual(self.run_cli(), tag + "\n")
        self.assertEqual(old.read_text(), "manually maintained\n")
        self.assertIn("verify_py312", (self.out / f"mambaforge-{tag}").read_text())

    def test_pagination_and_numeric_build_order(self):
        tags = ["26.10.0-10", "26.10.0-2"]
        releases = [self.installers(tag, [(f"Miniforge3-{tag}-Linux-x86_64.sh", "d" * 64)]) for tag in tags]
        next_url = forge.RELEASES_URL + "?page=2"
        self.responses[forge.RELEASES_URL] = page([
            release("26.10.0-11", prerelease=True), release("26.10.0-12", draft=True),
            release("latest"), release("26.1.1-0"), release("4.12.0-0"), releases[0],
        ], next_url)
        self.responses[next_url] = page([releases[1]])
        self.assertEqual(self.run_cli(), "26.10.0-2, 26.10.0-10\n")
        self.assertCountEqual([p.name for p in self.out.iterdir()], [f"miniforge3-{tag}" for tag in tags])

    def test_incomplete_or_invalid_release_writes_no_definitions(self):
        first_tag = "26.9.4-1"
        first = self.installers(first_tag, [(f"Miniforge3-{first_tag}-Linux-x86_64.sh", "a" * 64)])
        tag = "26.9.4-2"
        filename = f"Miniforge3-{tag}-Linux-x86_64.sh"
        for assets, contents in [
            ([filename], ""), ([filename + ".sha256"], ""),
            ([filename, filename + ".sha256"], "short  ./" + filename),
            ([filename, filename + ".sha256"], "a" * 64 + "  ./another-installer.sh"),
        ]:
            with self.subTest(assets=assets, contents=contents):
                self.installers(tag, [(filename, "a" * 64)])
                url = asset(filename + ".sha256")["browser_download_url"]
                self.responses[url] = Mock(text=contents)
                self.responses[forge.RELEASES_URL] = page([first, release(tag, *assets)])
                with self.assertRaises(ValueError):
                    self.run_cli()
                self.assertEqual(list(self.out.iterdir()), [])

    def test_http_errors_fail_without_writing_definitions(self):
        self.responses[forge.RELEASES_URL] = Mock(raise_for_status=Mock(side_effect=HTTPError("unavailable")))
        with self.assertRaises(HTTPError):
            self.run_cli()
        self.assertEqual(list(self.out.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
