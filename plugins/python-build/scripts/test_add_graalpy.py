import io
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import Mock

import add_graalpy as graalpy


def release(version="25.6.5", name="graalpy3.13", community=True):
    names = [name]
    if community:
        names.append(name + "-community")
    return {
        "tag_name": "graal-" + version,
        "draft": False,
        "prerelease": False,
        "assets": [
            {
                "name": f"{build}-{version}-{platform}.tar.gz",
                "digest": "sha256:" + str(index) * 64,
                "state": "uploaded",
            }
            for build in names
            for index, platform in enumerate(("linux-aarch64", "macos-aarch64", "linux-amd64"))
        ],
    }


class TestGraalPy(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.directory = Path(tmp.name)

    def test_release_tag_can_differ_from_archive_version(self):
        data = release("25.3.4.1")
        data["tag_name"] = "graal-25.3.4"
        data["assets"].extend([{"name": "graalpy.zip"}, {"name": "archive.tar.gz.sha256"}])
        scripts = dict(graalpy.definitions(data))
        self.assertEqual(set(scripts), {"graalpy3.13-25.3.4.1", "graalpy3.13-community-25.3.4.1"})
        oracle = scripts["graalpy3.13-25.3.4.1"]
        self.assertIn("VERSION='25.3.4.1'", oracle)
        self.assertIn("RELEASE_TAG='graal-25.3.4'", oracle)
        self.assertIn('graalpy3.13-community-${VERSION}" && echo', oracle)
        self.assertIn('"linux-amd64" )\n  checksum="' + "2" * 64 + '"', oracle)
        community = scripts["graalpy3.13-community-25.3.4.1"]
        self.assertNotIn("GFTC", community)
        self.assertIn("/${RELEASE_TAG}/graalpy3.13-community-${VERSION}-${graalpy_arch}.tar.gz#", community)

    def test_lts_without_community(self):
        scripts = dict(graalpy.definitions(release("25.0.5.1", "graalpy", community=False)))
        self.assertEqual(list(scripts), ["graalpy-25.0.5.1"])
        script = scripts["graalpy-25.0.5.1"]
        self.assertIn("GFTC", script)
        self.assertNotIn("community", script)
        self.assertIn('install_package "graalpy-${VERSION}"', script)

    def test_skip_old_or_unpublished_releases(self):
        for fields in ({"tag_name": "graal-25.0.2"}, {"tag_name": "graal-25.6.5-rc1"},
                       {"prerelease": True}, {"draft": True}):
            with self.subTest(fields=fields):
                self.assertEqual(list(graalpy.definitions(dict(release(), **fields))), [])

    def test_no_partial_output_on_invalid_release(self):
        for change in ({"digest": None}, {"digest": "sha256:1234"}, {"state": "open"},
                       {"name": "graalpy3.13-99.9.9-linux-aarch64.tar.gz"}):
            broken = release()
            broken["assets"][0].update(change)
            with self.subTest(change=change), self.assertRaises(ValueError):
                graalpy.add_versions([release("25.5.5"), broken], self.directory)
            self.assertEqual(list(self.directory.iterdir()), [])

    def test_missing_and_duplicate_assets(self):
        data = release()
        for assets in ([], data["assets"][:-1], data["assets"] + data["assets"][:1]):
            with self.assertRaises(ValueError):
                list(graalpy.definitions(dict(data, assets=assets)))

    def test_dry_run_resume_and_repeat(self):
        existing = self.directory / "graalpy3.13-25.6.5"
        existing.write_text("keep me", encoding="utf-8")
        new = self.directory / "graalpy3.13-community-25.6.5"
        with redirect_stdout(io.StringIO()) as out:
            self.assertEqual(graalpy.add_versions([release()], self.directory, dry_run=True), 0)
        self.assertIn(new.name, out.getvalue())
        self.assertFalse(new.exists())
        with redirect_stdout(io.StringIO()) as out:
            self.assertEqual(graalpy.add_versions([release()], self.directory), 0)
            self.assertEqual(graalpy.add_versions([release()], self.directory), 1)
        self.assertEqual(out.getvalue().splitlines(), [new.name])
        self.assertEqual(existing.read_text(encoding="utf-8"), "keep me")
        self.assertIn(b"copy ensurepip\n", new.read_bytes())

    def test_pagination(self):
        session = Mock()
        first = Mock(links={"next": {}})
        first.json.return_value = [release()]
        last = Mock(links={})
        last.json.return_value = [release("25.5.5")]
        session.get.side_effect = [first, last]
        releases = list(graalpy.list_releases(session))
        self.assertEqual([r["tag_name"] for r in releases], ["graal-25.6.5", "graal-25.5.5"])
        self.assertEqual(session.get.call_args[1]["params"]["page"], 2)
        first.raise_for_status.assert_called_once()
        last.raise_for_status.assert_called_once()
