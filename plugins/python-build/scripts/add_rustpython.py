#!/usr/bin/env python3
"""Script to add RustPython releases automagically.

Lists the version tags of the RustPython repository,
then writes a build script for any release which does not exist locally,
saving it to plugins/python-build/share/python-build.

RustPython doesn't publish release archives, so the scripts clone the tag
and pin it to its commit SHA, which python-build verifies.

A normal run prints the added versions, separated by commas. Exit status is
0 for additions, 1 when everything is already present, and 2 on errors.
"""
from pathlib import Path
import argparse
import logging
import os
import re
import sys

import requests

REPO_URL = "https://github.com/RustPython/RustPython"
TAGS_URL = "https://api.github.com/repos/RustPython/RustPython/tags"

here = Path(__file__).resolve()
OUT_DIR: Path = here.parent.parent / "share" / "python-build"

# Older releases don't build with a current Rust toolchain
# or can't install a current pip
MIN_VERSION = (0, 5, 0)

SCRIPT = """
require_cargo
install_git "rustpython-{version}" "{url}" "{version}:{sha}" rustpython ensurepip
""".lstrip()


logger = logging.getLogger(__name__)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-d", "--dry-run", action="store_true", help="Print the definitions without writing them")
    parser.add_argument("-v", "--verbose", action="store_true", help="Increase verbosity")
    args = parser.parse_args(argv)
    logging.basicConfig(level=logging.DEBUG if args.verbose else logging.INFO)

    with requests.Session() as session:
        if token := os.environ.get("GITHUB_TOKEN"):
            session.headers["Authorization"] = f"Bearer {token}"
        versions = list_versions(session)

    added = []
    for version, sha in versions:
        path = OUT_DIR / f"rustpython-{version}"
        if path.exists():
            logger.debug("%s already exists", path.name)
            continue
        logger.info("Adding %s", path.name)
        code = SCRIPT.format(version=version, url=REPO_URL, sha=sha)
        if args.dry_run:
            print(f"---- DRY RUN SCRIPT FOR {path} ----")
            print(code, end="")
        else:
            with path.open("x", encoding="utf-8", newline="\n") as output:
                output.write(code)
        added.append(version)
    if added and not args.dry_run:
        print(", ".join(added))
    return 0 if added else 1


def list_versions(session: requests.Session) -> list[tuple[str, str]]:
    """Get release versions and their commit SHAs, oldest first."""
    versions = {}
    url = TAGS_URL
    params = {"per_page": 100}
    while url:
        response = session.get(url, params=params, timeout=30)
        response.raise_for_status()
        for tag in response.json():
            name = tag["name"]
            if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", name):
                continue
            if tuple(int(n) for n in name.split(".")) < MIN_VERSION:
                continue
            sha = tag["commit"]["sha"]
            if not re.fullmatch(r"[0-9a-f]{40}", sha):
                raise ValueError(f"Invalid Git commit for RustPython {name}")
            if versions.setdefault(name, sha) != sha:
                raise ValueError(f"Conflicting commits for RustPython {name}")
        url = response.links.get("next", {}).get("url")
        params = None
    return sorted(versions.items(), key=lambda v: tuple(int(n) for n in v[0].split(".")))


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:
        logging.exception("Unhandled exception occurred")
        sys.exit(2)
