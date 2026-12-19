import io
import tempfile
import unittest
from contextlib import ExitStack, redirect_stdout
from pathlib import Path
from unittest.mock import Mock, call, patch

from requests import HTTPError

import add_rustpython as rustpython


def tag(name, sha):
    return {"name": name, "commit": {"sha": sha}}


def page(tags, next_url=None):
    return Mock(json=Mock(return_value=tags), links={"next": {"url": next_url}} if next_url else {})


class RustPythonTests(unittest.TestCase):
    def setUp(self):
        stack = ExitStack()
        self.addCleanup(stack.close)
        self.out = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        stack.enter_context(patch.object(rustpython, "OUT_DIR", self.out))
        session = stack.enter_context(patch.object(rustpython.requests, "Session"))
        self.get = session.return_value.__enter__.return_value.get

    def run_cli(self, *args):
        with redirect_stdout(io.StringIO()) as stdout:
            status = rustpython.main(args)
        return status, stdout.getvalue()

    def test_paginated_stable_tags_preserve_existing_definitions(self):
        tracked = self.out / "rustpython-0.5.0"
        tracked.write_text("local build steps\n")
        first = page([tag("0.10.0", "a" * 40), tag("0.6.0-rc.1", "b" * 40),
                      tag("2026-12-07-main-111", "c" * 40), tag("0.4.0", "d" * 40)], "next-page")
        second = page([tag("0.6.0", "e" * 40), tag("0.5.0", "f" * 40), tag("0.10.0", "a" * 40)])
        self.get.side_effect = [first, second, first, second]
        self.assertEqual(self.run_cli(), (0, "0.6.0, 0.10.0\n"))
        self.assertEqual(self.get.call_args_list, [
            call(rustpython.TAGS_URL, params={"per_page": 100}, timeout=30),
            call("next-page", params=None, timeout=30),
        ])
        self.assertCountEqual([p.name for p in self.out.iterdir()],
                              ["rustpython-0.5.0", "rustpython-0.6.0", "rustpython-0.10.0"])
        for version, sha in [("0.6.0", "e" * 40), ("0.10.0", "a" * 40)]:
            self.assertEqual((self.out / f"rustpython-{version}").read_text(),
                             "require_cargo\n"
                             f'install_git "rustpython-{version}" "https://github.com/RustPython/RustPython" '
                             f'"{version}:{sha}" rustpython ensurepip\n')
        self.assertEqual(self.run_cli(), (1, ""))
        self.assertEqual(tracked.read_text(), "local build steps\n")

    def test_dry_run_preserves_the_cli_exit_status_without_writing(self):
        self.get.return_value = page([tag("0.5.0", "a" * 40)])
        status, preview = self.run_cli("--dry-run")
        self.assertEqual(status, 0)
        self.assertIn('"0.5.0:' + "a" * 40 + '"', preview)
        self.assertEqual(list(self.out.iterdir()), [])
        self.get.return_value = page([tag("0.4.0", "a" * 40)])
        self.assertEqual(self.run_cli("--dry-run"), (1, ""))

    def test_invalid_or_conflicting_commit_aborts_the_batch(self):
        for bad, error in [(tag("0.7.0", "c" * 12), "Invalid Git commit"),
                           (tag("0.6.0", "d" * 40), "Conflicting commits")]:
            with self.subTest(tag=bad):
                self.get.return_value = page([tag("0.6.0", "a" * 40), bad])
                with self.assertRaisesRegex(ValueError, error):
                    self.run_cli()
                self.assertEqual(list(self.out.iterdir()), [])

    def test_failed_later_page_leaves_no_partial_definitions(self):
        failed = Mock(raise_for_status=Mock(side_effect=HTTPError("unavailable")))
        self.get.side_effect = [page([tag("0.6.0", "a" * 40)], "next-page"), failed]
        with self.assertRaises(HTTPError):
            self.run_cli()
        self.assertEqual(list(self.out.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
