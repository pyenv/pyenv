#!/usr/bin/env python3
"""Script to add Jython releases automagically.

Lists the GitHub releases of Jython,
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

RELEASES_URL = "https://api.github.com/repos/jython/jython/releases"

here = Path(__file__).resolve()
OUT_DIR: Path = here.parent.parent / "share" / "python-build"

SCRIPT = """
require_java
unrequire_python27
install_jar "jython-{version}" "{url}#{sha256}" jython

case "$(pypy_architecture 2>/dev/null || true)" in
"osx64"|"osarm64"|"win32" )
  # Jython does not seem to work properly on OSX/windows unless JAVA_HOME is set
  if [ -z "${{JAVA_HOME:-}}" ]; then
    colorize 1 "WARNING: "
    echo "Please ensure that your JAVA_HOME environment variable is set correctly!"
    echo "See http://bugs.jython.org/issue2346 for details."
  fi
  ;;
esac
""".lstrip()


args = None
logger = logging.getLogger(__name__)


def main() -> int:
    session = requests.Session()
    if token := os.environ.get("GITHUB_TOKEN"):
        session.headers["Authorization"] = f"Bearer {token}"

    added = False
    for version, url, sha256 in list_releases(session):
        path = OUT_DIR / f"jython-{version}"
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
    """Gets the release versions with the URLs and checksums of their installers, oldest first."""
    response = session.get(RELEASES_URL, params={"per_page": 100}, timeout=30)
    response.raise_for_status()
    releases = []
    for release in response.json():
        if release["draft"] or release["prerelease"]:
            continue
        version = Version(release["tag_name"])
        assets = {asset["name"]: asset for asset in release["assets"]}
        installer = assets.get(f"jython-installer-{version}.jar")
        if not installer:
            logger.warning("Skipping %s: its installer isn't uploaded yet", version)
            continue
        if not installer["digest"]:
            raise ValueError(f"GitHub has no checksum for {installer['name']}")
        releases.append((version, installer["browser_download_url"], installer["digest"].removeprefix("sha256:")))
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
