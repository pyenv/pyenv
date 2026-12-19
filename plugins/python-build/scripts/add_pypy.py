#!/usr/bin/env python3
"""Add missing PyPy build definitions and print the releases added, separated by commas."""
from pathlib import Path
import argparse
import logging
import re
import subprocess
import sys

from requests_html import HTMLSession

# https://downloads.python.org/pypy/versions.json doesn't contain
# checksums, so using checksums.html instead.
# More convenient than calculating them from downloads.
PYPY_GIT = "https://github.com/pypy/pypy"
PYPY_CHECKSUMS = "https://pypy.org/checksums.html"
ARCHIVE = re.compile(
    r"(?<!\S)([0-9a-f]{64})\s+\*?pypy(\d+\.\d+)-v(\d+\.\d+\.\d+)-"
    r"(\w+)\.tar\.(gz|bz2)(?!\S)"
)
BINARY_ARCHES = ("aarch64", "linux32", "linux64", "macos_arm64", "macos_x86_64")

here = Path(__file__).resolve()
OUT_DIR: Path = here.parent.parent / "share" / "python-build"

EXCLUDED_RELEASES = []  # none for now

# Note: Remember to escape/unescape curly braces when editing the bash script
SCRIPT_BIN = """
VERSION='{version_pypy}'
PYVER='{version_python}'

# https://www.pypy.org/checksums.html
aarch64_archive='{aarch64}'
linux32_archive='{linux32}'
linux64_archive='{linux64}'
osarm64_archive='{macos_arm64}'
osx64_archive='{macos_x86_64}'

### end of manual settings - following lines same for every download

function install_pypy_binary {{
    # pypy architecture tag
    local ARCH="${{1}}"
    local basever="pypy${{PYVER}}-v${{VERSION}}"

    # defaults
    local pkg="${{ARCH}}" # assume matches
    local archive

    # Select the archive and upstream platform name.
    case "${{ARCH}}" in
    'linux-aarch64' )
      archive="${{aarch64_archive}}"
      pkg='aarch64'
      ;;
    'linux' )
      archive="${{linux32_archive}}"
      pkg='linux32'
      ;;
    'linux64' )
      archive="${{linux64_archive}}"
      ;;
    'osarm64' )
      archive="${{osarm64_archive}}"
      pkg='macos_arm64'
      ;;
    'osx64' )
      if require_osx_version "10.15"; then
        archive="${{osx64_archive}}"
        pkg='macos_x86_64'
      else
        pypy_binary_unavailable "${{ARCH}}, OS X < 10.15" "${{BASH_SOURCE[0]##*/}}-src"
      fi
      ;;
    * )
      pypy_binary_unavailable "${{ARCH}}" "${{BASH_SOURCE[0]##*/}}-src"
      ;;
    esac

    local baseurl="https://downloads.python.org/pypy/${{basever}}"

    install_package "${{basever}}-${{pkg}}" "${{baseurl}}-${{pkg}}.${{archive}}" 'pypy' "verify_py${{PYVER//./}}" '{ensurepip}'
}}

install_pypy_binary "$(pypy_architecture 2>/dev/null || true)"
""".lstrip()

SCRIPT_SRC = """
VERSION='{version_pypy}'
PYVER='{version_python}'

sha={sha}

### end of manual settings - following lines same for every download

{dependencies}
install_git "pypy${{PYVER}}-v${{VERSION}}-src" {repo} "release-pypy${{PYVER}}-v${{VERSION}}:$sha" pypy_builder "verify_py${{PYVER//./}}" '{ensurepip}'
""".lstrip()


def release_checksums(page):
    releases = {}
    for block in page.find("pre.literal-block"):
        for digest, python_version, pypy_version, arch, ext in ARCHIVE.findall(block.text):
            archives = releases.setdefault((python_version, pypy_version), {})
            if archives.setdefault((arch, ext), digest) != digest:
                raise ValueError(f"Conflicting checksums for pypy{python_version}-{pypy_version} {arch}.tar.{ext}")
    if not releases:
        raise ValueError("No stable PyPy releases found on the checksums page")
    return releases


def binary_definition(settings, archives):
    files = {}
    for arch in BINARY_ARCHES:
        for ext in ("bz2", "gz"):
            if (arch, ext) in archives:
                files[arch] = f"tar.{ext}#{archives[arch, ext]}"
                break
        else:
            name = f"pypy{settings['version_python']}-{settings['version_pypy']}"
            raise ValueError(f"Missing {arch} checksum for {name}")
    return SCRIPT_BIN.format(**settings, **files)


def source_definition(settings):
    version = tuple(map(int, settings["version_pypy"].split(".")))
    tag = f"release-pypy{settings['version_python']}-v{settings['version_pypy']}"
    ref = subprocess.check_output(
        ["git", "ls-remote", "--exit-code", "--refs", PYPY_GIT, f"refs/tags/{tag}"],
        text=True, timeout=30,
    )
    if version < (7, 3, 18):
        dependencies = (
            'prefer_openssl11\n'
            'install_package "openssl-1.1.1f" "https://www.openssl.org/source/openssl-1.1.1f.tar.gz'
            '#186c6bfe6ecfba7a5b48c47f8a1673d0f3b0e5ba2e25602dd23b629975da3f35" '
            'mac_openssl --if has_broken_mac_openssl'
        )
    else:
        dependencies = "require_openssl3"
    if version >= (7, 3, 21):
        dependencies += '\nPYTHON_BUILD_HOMEBREW_TCLTK_FORMULA="${PYTHON_BUILD_HOMEBREW_TCLTK_FORMULA:-tcl-tk tcl-tk@8}"'
    return SCRIPT_SRC.format(**settings, repo=PYPY_GIT, sha=ref.split()[0], dependencies=dependencies)


def generate(page, out_dir, dry_run=False):
    definitions = {}
    added = set()
    for (python_version, pypy_version), archives in release_checksums(page).items():
        name = f"pypy{python_version}-{pypy_version}"
        if name in EXCLUDED_RELEASES:
            continue
        binary = out_dir / name
        source = out_dir / (name + "-src")
        if binary.is_file() and source.is_file():
            continue

        settings = {
            "version_python": python_version,
            "version_pypy": pypy_version,
            "ensurepip": "ensurepip_lt21" if python_version == "2.7" else "ensurepip",
        }
        if not binary.is_file():
            definitions[binary] = binary_definition(settings, archives)
        if not source.is_file():
            definitions[source] = source_definition(settings)
        added.add(pypy_version)

    for path, code in definitions.items():
        if dry_run:
            print(f"---- DRY RUN SCRIPT FOR {path} ----")
            print(code)
        else:
            path.write_text(code, encoding="utf-8")
    return sorted(added, key=lambda v: tuple(map(int, v.split("."))))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-d", "--dry-run", action="store_true",
                        help="Do not write scripts, just report them to stdout")
    args = parser.parse_args()
    with HTMLSession() as session:
        response = session.get(PYPY_CHECKSUMS, timeout=30)
        response.raise_for_status()
        added = generate(response.html, OUT_DIR, args.dry_run)
    if added and not args.dry_run:
        print(", ".join(added))


if __name__ == "__main__":
    try:
        main()
    except Exception:
        logging.exception("Unhandled exception occurred")
        sys.exit(2)
