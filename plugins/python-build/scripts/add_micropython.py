#!/usr/bin/env python3
"""Script to add MicroPython releases automagically.

Lists the GitHub releases of MicroPython,
then writes a build script for any release which does not exist locally,
saving it to plugins/python-build/share/python-build.

Prints the added versions to stdout.
"""
from pathlib import Path
import argparse
import logging
import os
import sys

from packaging.version import Version
import requests

RELEASES_URL = "https://api.github.com/repos/micropython/micropython/releases"

here = Path(__file__).resolve()
OUT_DIR: Path = here.parent.parent / "share" / "python-build"

# Older releases need patches to build with current compilers
MIN_VERSION = Version("1.27.0")

SCRIPT = """
install_package micropython-{version} {url}#{sha256} micropython
""".lstrip()


args = None
logger = logging.getLogger(__name__)


def main() -> int:
    session = requests.Session()
    if token := os.environ.get("GITHUB_TOKEN"):
        session.headers["Authorization"] = f"Bearer {token}"

    added = False
    for version, url, sha256 in list_releases(session):
        path = OUT_DIR / f"micropython-{version}"
        if path.exists():
            logger.debug("%s already exists", path.name)
            continue
        logger.info("Adding %s", path.name)
        code = SCRIPT.format(version=version, url=url, sha256=sha256)
        if args.dry_run:
            print(f"---- DRY RUN SCRIPT FOR {path} ----")
            print(code, end="")
        else:
            path.write_text(code, encoding="utf-8")
            print(version)
        added = True
    return 0 if added else 1


def list_releases(session: requests.Session) -> list[tuple[Version, str, str]]:
    """Gets the release versions with the URLs and checksums of their source archives, oldest first."""
    response = session.get(RELEASES_URL, params={"per_page": 100}, timeout=30)
    response.raise_for_status()
    releases = []
    for release in response.json():
        version = Version(release["tag_name"])
        if release["draft"] or release["prerelease"] or version < MIN_VERSION:
            continue
        assets = {asset["name"]: asset for asset in release["assets"]}
        archive = assets.get(f"micropython-{version}.tar.xz")
        if not archive:
            # Not uploaded yet, or never (like for 1.22.1)
            logger.warning("Skipping %s: it has no source archive", version)
            continue
        if not archive["digest"]:
            raise ValueError(f"GitHub has no checksum for {archive['name']}")
        releases.append((version, archive["browser_download_url"], archive["digest"].removeprefix("sha256:")))
    return sorted(releases)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "-d", "--dry-run", action="store_true",
        help="Do not write scripts, just report them to stdout",
    )
    parser.add_argument(
        "-v", "--verbose", action="store_true",
        help="Increase verbosity",
    )
    args = parser.parse_args()
    logging.basicConfig(level=logging.DEBUG if args.verbose else logging.INFO)
    try:
        sys.exit(main())
    except Exception:
        logging.exception("Unhandled exception occurred")
        sys.exit(2)
