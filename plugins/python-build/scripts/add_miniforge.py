#!/usr/bin/env python3
"""Add missing Miniforge and Mambaforge definitions and print the release tags added."""
from pathlib import Path
import argparse
import logging
import os
import re

import requests

logger = logging.getLogger(__name__)

MINIFORGE_REPO = 'conda-forge/miniforge'
RELEASES_URL = f'https://api.github.com/repos/{MINIFORGE_REPO}/releases'

SKIPPED_RELEASES = [
    '4.13.0-0',     #has no Mambaforge. We already generated scripts for Miniforge
    '22.11.1-0',    #MacOS packages are broken (have broken dep tarballs, downloading them fails with 403)
    '22.11.1-1',    #MacOS packages are broken (have broken dep tarballs, downloading them fails with 403)
    '22.11.1-2',    #MacOS packages are broken (have broken dep tarballs, downloading them fails with 403)
    '25.3.0-0',     #marked as prerelease, no Linux version
    '25.11.0-0',    #regression reported in constructor, re-released as 25.11.0-1 with hotfix bumping to constructor>=3.14 (was >=3.12, 3.13 implicit)
    '26.1.1-0',     #prerelease, no binary assets
    '26.1.1-1',     #prerelease, no binary assets
]

install_script_fmt = """
case "$(anaconda_architecture 2>/dev/null || true)" in
{install_lines}
* )
  {{ echo
    colorize 1 "ERROR"
    echo ": The binary distribution of {flavor} is not available for $(anaconda_architecture 2>/dev/null || true)."
    echo
  }} >&2
  exit 1
  ;;
esac
""".lstrip()

install_line_fmt = """
"{platform}" )
  install_script "{filename}" "{url}#{sha}" "miniconda" verify_py{py_version}
  ;;
""".strip()

here = Path(__file__).resolve()
out_dir: Path = here.parent.parent / "share" / "python-build"


def version_tuple(version):
    return tuple(int(part) for part in version.replace("-", ".").split("."))

def py_version(version):
    """Suffix for `verify_pyXXX` to call in the generated build script"""
    version_tuple_ = version_tuple(version)
    # current version: mentioned under https://github.com/conda-forge/miniforge?tab=readme-ov-file#requirements-and-installers
    # transition points:
    # https://github.com/conda-forge/miniforge/blame/main/Miniforge3/construct.yaml
    # look for "- python <version>" in non-pypy branch and which tag the commit is first in
    if version_tuple_ >= (26,5,3):
        # https://github.com/conda-forge/miniforge/commit/8ae029d5f17e34e93fec2d9bfe708ba9175adf08
        return "314"
    if version_tuple_ >= (26,1):
        # https://github.com/conda-forge/miniforge/commit/0016367731e52c67234d6d0e7e6a24c6bf7673e4
        return "313"
    if version_tuple_ >= (24,5):
        # yes, they jumped from 3.10 directly to 3.12
        # https://github.com/conda-forge/miniforge/commit/bddad0baf22b37cfe079e47fd1680fdfb2183590
        return "312"
    if version_tuple_ >= (4,14):
        return "310"
    raise ValueError("Bundled Python version unknown for release `%s'"%version)


def list_releases(session):
    url = RELEASES_URL
    params = {"per_page": 100}
    token = os.environ.get("GITHUB_TOKEN")
    headers = {"Authorization": f"Bearer {token}"} if token else {}
    while url:
        response = session.get(url, params=params, headers=headers, timeout=30)
        response.raise_for_status()
        for release in response.json():
            tag = release["tag_name"]
            if release["draft"] or release["prerelease"] or tag in SKIPPED_RELEASES:
                continue
            if re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+-[0-9]+", tag) and version_tuple(tag) >= (4, 14):
                yield release
        url = response.links.get("next", {}).get("url")
        params = None


def download_sha(session, url, filename):
    response = session.get(url, timeout=30)
    response.raise_for_status()
    fields = response.text.split()
    if len(fields) == 2:
        digest, name = fields
        expected_names = (filename, "./" + filename, "*" + filename, "*./" + filename)
        if name in expected_names and re.fullmatch(r"[0-9a-fA-F]{64}", digest):
            return digest.lower()
    raise ValueError(f"Invalid checksum for {filename}")


def render_definition(session, assets, flavor, tag):
    prefix = f"{flavor}-{tag}-"
    by_platform = {}
    for asset in assets:
        name = asset["name"]
        if not name.startswith(prefix):
            continue
        platform, _, extension = name[len(prefix):].partition(".")
        if extension in ("sh", "sh.sha256") and re.fullmatch(r"(?:Linux|MacOSX)-[A-Za-z0-9_]+", platform):
            by_platform.setdefault(platform, {})[extension] = asset["browser_download_url"]

    if not by_platform:
        raise ValueError(f"No Unix installers for {flavor} {tag}")

    lines = []
    python = py_version(tag)
    for platform, files in sorted(by_platform.items()):
        filename = f"{prefix}{platform}.sh"
        if "sh" not in files or "sh.sha256" not in files:
            raise ValueError(f"Incomplete {flavor} release: expected both {filename} and {filename}.sha256")
        lines.append(install_line_fmt.format(
            platform=platform, filename=filename, url=files["sh"],
            sha=download_sha(session, files["sh.sha256"], filename), py_version=python,
        ))
    return install_script_fmt.format(install_lines="\n".join(lines), flavor=flavor.rstrip("3"))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-d", "--dry-run", action="store_true", help="Print the definitions without writing them")
    parser.add_argument("-v", "--verbose", action="store_true", help="Increase logging verbosity")
    args = parser.parse_args(argv)
    logging.basicConfig(level=logging.DEBUG if args.verbose else logging.INFO)

    pending = {}
    added = set()
    with requests.Session() as session:
        for release in list_releases(session):
            tag = release["tag_name"]
            # Mambaforge was retired in 24.11.2-0.
            flavors = ("Miniforge3", "Mambaforge") if version_tuple(tag) < (24, 11, 2) else ("Miniforge3",)
            for flavor in flavors:
                path = out_dir / f"{flavor.lower()}-{tag}"
                if not path.exists():
                    pending[path] = render_definition(session, release["assets"], flavor, tag)
                    added.add(tag)

    for path, script in sorted(pending.items()):
        if args.dry_run:
            print(f"---- DRY RUN SCRIPT FOR {path} ----")
            print(script, end="")
        else:
            logger.info("Writing %s", path.name)
            with path.open("x", encoding="utf-8", newline="\n") as output:
                output.write(script)
    if added and not args.dry_run:
        print(", ".join(sorted(added, key=version_tuple)))


if __name__ == "__main__":
    main()
