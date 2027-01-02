#!/usr/bin/env python3
"""Add missing GraalPy binary definitions from Oracle's GitHub releases."""
import argparse
from collections import defaultdict
import logging
import os
from pathlib import Path
import re
import sys

import requests

OUT_DIR = Path(__file__).resolve().parents[1] / "share" / "python-build"
RELEASES = "https://api.github.com/repos/oracle/graalpython/releases"
# 25.0.3 and later have native archives for these three platforms.
REQUIRED = ("linux-amd64", "linux-aarch64", "macos-aarch64")
PLATFORMS = (*REQUIRED, "macos-amd64")
VERSION = r"[0-9]+(?:\.[0-9]+){2,3}"
ARCHIVE = re.compile(
    rf"(graalpy(?:3\.[0-9]+)?(?:-community)?)-({VERSION})-"
    rf"({'|'.join(PLATFORMS)})\.tar\.gz"
)

# Based on the Oracle and Community definitions for GraalPy 25.6.5.
SCRIPT = """\
# Copyright (c) 2026, Oracle and/or its affiliates.
VERSION='%(version)s'
RELEASE_TAG='%(tag)s'

%(notice)sgraalpy_arch="$(graalpy_architecture 2>/dev/null || true)"

case "$graalpy_arch" in
%(cases)s* )
  { echo
    colorize 1 "ERROR"
    echo ": No binary distribution of GraalPy is available for $(uname -sm)."
    echo
  } >&2
  exit 1
  ;;
esac

install_package "%(name)s-${VERSION}" "https://github.com/oracle/graalpython/releases/download/${RELEASE_TAG}/%(name)s-${VERSION}-${graalpy_arch}.tar.gz#${checksum}" copy ensurepip
"""

ORACLE_NOTICE = """\
colorize 1 "GraalPy 23.1 and later installed by python-build use the faster Oracle GraalVM distribution" && echo
colorize 1 "Oracle GraalVM uses the GFTC license, which is free for development and production use, see https://medium.com/graalvm/161527df3d76" && echo
"""
COMMUNITY_NOTICE = """\
colorize 1 "The GraalVM Community Edition variant of GraalPy is also available, under the name %s-community-${VERSION}" && echo
"""


def list_releases(session):
    page = 1
    while True:
        response = session.get(RELEASES, params={"per_page": 100, "page": page}, timeout=30)
        response.raise_for_status()
        yield from response.json()
        if "next" not in response.links:
            return
        page += 1


def definitions(release):
    tag = release["tag_name"]
    match = re.fullmatch(rf"graal-({VERSION})", tag)
    if not match or release["draft"] or release["prerelease"]:
        return
    tag_version = match[1]
    if tuple(map(int, tag_version.split("."))) < (25, 0, 3):
        return

    builds = defaultdict(dict)
    for asset in release["assets"]:
        match = ARCHIVE.fullmatch(asset["name"])
        if not match:
            continue
        # graal-25.3.4, for example, ships 25.3.4.1 archives.
        name, version, platform = match.groups()
        if version != tag_version and not version.startswith(tag_version + "."):
            raise ValueError(f"{tag}: unexpected archive version in {asset['name']}")
        digest = re.fullmatch(r"sha256:([0-9a-f]{64})", asset.get("digest") or "")
        if not digest or asset["state"] != "uploaded":
            raise ValueError(f"{tag}: incomplete upload or invalid SHA-256 for {asset['name']}")
        checksums = builds[name, version]
        if platform in checksums:
            raise ValueError(f"{tag}: duplicate archive {asset['name']}")
        checksums[platform] = digest[1]

    if not builds:
        raise ValueError(f"{tag}: no supported GraalPy archives")
    for (name, version), checksums in sorted(builds.items()):
        missing = set(REQUIRED) - checksums.keys()
        if missing:
            raise ValueError(f"{tag}: missing {name} archives for {sorted(missing)}")
        cases = "".join(
            f'"{arch}" )\n  checksum="{checksums[arch]}"\n  ;;\n'
            for arch in PLATFORMS if arch in checksums
        )
        notice = ""
        if not name.endswith("-community"):
            notice = ORACLE_NOTICE
            # LTS fixes such as 25.0.5.1 may have no Community build.
            if (name + "-community", version) in builds:
                notice += COMMUNITY_NOTICE % name
            notice += "\n"
        yield f"{name}-{version}", SCRIPT % {
            "name": name, "version": version, "tag": tag, "cases": cases, "notice": notice,
        }


def add_versions(releases, directory, dry_run=False):
    # Validate the whole index before writing any files.
    pending = {}
    for release in releases:
        for name, script in definitions(release):
            path = directory / name
            if path.exists() or path.is_symlink():
                continue
            if path in pending and pending[path] != script:
                raise ValueError(f"Conflicting definitions for {name}")
            pending[path] = script

    for path, script in sorted(pending.items()):
        if dry_run:
            print(f"---- DRY RUN SCRIPT FOR {path} ----")
            print(script, end="")
        else:
            with path.open("x", encoding="utf-8", newline="\n") as f:
                f.write(script)
            print(path.name)
    return 0 if pending else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-d", "--dry-run", action="store_true", help="Print definitions without writing them")
    args = parser.parse_args()
    with requests.Session() as session:
        if token := os.environ.get("GITHUB_TOKEN"):
            session.headers["Authorization"] = f"Bearer {token}"
        return add_versions(list_releases(session), OUT_DIR, args.dry_run)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:
        logging.exception("Failed to add GraalPy definitions")
        sys.exit(2)
