#!/usr/bin/env python3
"""Verify Sigstore signatures for CPython release artifacts in python-build."""

from __future__ import annotations

import argparse
import json
import logging
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import time
import urllib.parse

import packaging.version
import requests

logger = logging.getLogger(__name__)

SHARE_DIR = pathlib.Path(__file__).resolve().parent.parent / "share" / "python-build"
PYTHON_FTP_HOST = "www.python.org"
PYTHON_FTP_PATH_PREFIX = "/ftp/python/"
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
INSTALL_PACKAGE_RE = re.compile(
    r"""(?:^|[;&|]\s*|\b(?:then|else)\s+)install_package\s+"""
    r"""(?:"(?P<dq_pkg>[^"]+)"|'(?P<sq_pkg>[^']+)'|(?P<uq_pkg>\S+))\s+"""
    r"""(?:"(?P<dq_url>[^"]+)"|'(?P<sq_url>[^']+)'|(?P<uq_url>\S+))"""
)
MAX_BUNDLE_BYTES = 1024 * 1024  # 1 MiB
REQUEST_TIMEOUT, DOWNLOAD_RETRIES, VERIFY_TIMEOUT = 30, 3, 120

# Official CPython Release Manager OIDC identities and issuers:
# https://www.python.org/downloads/metadata/sigstore/
RELEASE_MANAGERS: dict[tuple[int, int], tuple[str, str]] = {
    (3, 7): ("nad@python.org", "https://github.com/login/oauth"),
    (3, 8): ("lukasz@langa.pl", "https://github.com/login/oauth"),
    (3, 9): ("lukasz@langa.pl", "https://github.com/login/oauth"),
    (3, 10): ("pablogsal@python.org", "https://accounts.google.com"),
    (3, 11): ("pablogsal@python.org", "https://accounts.google.com"),
    (3, 12): ("thomas@python.org", "https://accounts.google.com"),
    (3, 13): ("thomas@python.org", "https://accounts.google.com"),
    (3, 14): ("hugo@python.org", "https://github.com/login/oauth"),
    (3, 15): ("hugo@python.org", "https://github.com/login/oauth"),
    (3, 16): ("savannah@python.org", "https://github.com/login/oauth"),
    (3, 17): ("savannah@python.org", "https://github.com/login/oauth"),
}

# First release in each pre-3.12 series with Sigstore bundles; >= 3.12 always verified.
SIGSTORE_MIN_VERSIONS: dict[tuple[int, int], packaging.version.Version] = {
    (3, 7): packaging.version.Version("3.7.14"),
    (3, 8): packaging.version.Version("3.8.14"),
    (3, 9): packaging.version.Version("3.9.14"),
    (3, 10): packaging.version.Version("3.10.7"),
    (3, 11): packaging.version.Version("3.11.0"),
}


class SigstoreError(Exception):
    pass


class SigstoreNetworkError(SigstoreError):
    pass


class SigstoreVerificationError(SigstoreError):
    pass


def get_release_manager(version: packaging.version.Version) -> tuple[str, str] | None:
    series = (version.major, version.minor)
    if series < (3, 7):
        return None
    min_ver = SIGSTORE_MIN_VERSIONS.get(series)
    if min_ver is not None and version < min_ver:
        return None
    if series not in RELEASE_MANAGERS:
        raise SigstoreVerificationError(
            f"No Sigstore release manager for CPython {version.major}.{version.minor}; update RELEASE_MANAGERS"
        )
    return RELEASE_MANAGERS[series]


def validate_cpython_url(url: str, *, version: packaging.version.Version | None = None) -> str:
    parsed = urllib.parse.urlsplit(url)
    suffixes = (".tar.xz", ".tgz")
    if (
        url != f"https://{PYTHON_FTP_HOST}{parsed.path}"
        or not parsed.path.startswith(PYTHON_FTP_PATH_PREFIX)
        or ".." in parsed.path.split("/")
        or not parsed.path.endswith(suffixes)
    ):
        raise SigstoreVerificationError(f"Disallowed CPython artifact URL: {url!r}")
    if version is not None:
        expected = {f"{PYTHON_FTP_PATH_PREFIX}{version.base_version}/Python-{version}{s}" for s in suffixes}
        if parsed.path not in expected:
            raise SigstoreVerificationError(f"Artifact URL path {parsed.path!r} does not match version {version}")
    return url


def download_sigstore_bundle(
    tarball_url: str, *, version: packaging.version.Version | None = None, session=None, sleep_fn=time.sleep
) -> bytes:
    bundle_url = validate_cpython_url(tarball_url, version=version) + ".sigstore"
    requester = session if session is not None else requests
    last_error: Exception | None = None
    for attempt in range(1, DOWNLOAD_RETRIES + 1):
        try:
            with requester.get(bundle_url, stream=True, timeout=REQUEST_TIMEOUT) as response:
                if 400 <= response.status_code < 500:
                    raise SigstoreNetworkError(f"HTTP {response.status_code} fetching {bundle_url}")
                response.raise_for_status()
                chunks = bytearray()
                for chunk in response.iter_content(chunk_size=8192):
                    chunks.extend(chunk)
                    if len(chunks) > MAX_BUNDLE_BYTES:
                        raise SigstoreNetworkError(f"Sigstore bundle {bundle_url} exceeds {MAX_BUNDLE_BYTES} bytes")
                if not chunks:
                    raise SigstoreNetworkError(f"Empty Sigstore bundle from {bundle_url}")
                return bytes(chunks)
        except SigstoreNetworkError:
            raise
        except requests.RequestException as exc:
            last_error = exc
            if attempt < DOWNLOAD_RETRIES:
                logger.warning("Retrying %s (%d/%d): %s", bundle_url, attempt, DOWNLOAD_RETRIES, exc)
                sleep_fn(float(attempt))
    raise SigstoreNetworkError(f"Network error fetching {bundle_url} after {DOWNLOAD_RETRIES} attempts: {last_error}") from last_error


def verify_artifact(
    version: packaging.version.Version, tarball_url: str, sha256: str,
    *, session=None, run_cmd=subprocess.run, sleep_fn=time.sleep,
) -> bool:
    rm = get_release_manager(version)
    if rm is None:
        logger.info("Skipping Sigstore verification for pre-Sigstore CPython %s", version)
        return False
    identity, oidc_issuer = rm
    validated_url = validate_cpython_url(tarball_url, version=version)
    if not SHA256_RE.fullmatch(sha256):
        raise SigstoreVerificationError(f"Invalid SHA256 checksum: {sha256!r}")
    bundle_bytes = download_sigstore_bundle(validated_url, version=version, session=session, sleep_fn=sleep_fn)

    with tempfile.TemporaryDirectory() as tmpdir:
        bundle_path = pathlib.Path(tmpdir) / "artifact.sigstore"
        bundle_path.write_bytes(bundle_bytes)
        cmd = [
            sys.executable, "-m", "sigstore", "verify", "identity",
            "--bundle", str(bundle_path), "--cert-identity", identity,
            "--cert-oidc-issuer", oidc_issuer, f"sha256:{sha256}",
        ]
        try:
            proc = run_cmd(
                cmd, capture_output=True, text=True, encoding="utf-8", errors="replace",
                check=False, timeout=VERIFY_TIMEOUT,
            )
        except (OSError, subprocess.SubprocessError) as exc:
            raise SigstoreVerificationError(f"Failed to run sigstore for {validated_url}: {exc}") from exc

    if proc.returncode != 0:
        details = (proc.stderr or proc.stdout or "").strip()
        if any(h in details.lower() for h in ("tuf", "connectionerror", "timed out", "max retries")):
            raise SigstoreNetworkError(f"Sigstore trust-root network error for {validated_url}: {details}")
        raise SigstoreVerificationError(
            f"Sigstore verification failed for {validated_url} (identity={identity}, issuer={oidc_issuer}, sha256={sha256}): {details}"
        )
    logger.info("Verified Sigstore signature for %s (identity=%s)", validated_url, identity)
    return True


def _resolve_thunk(version_name: str, text: str) -> str | None:
    lines = [l.strip() for l in text.splitlines() if l.strip() and not l.strip().startswith("#")]
    if version_name.endswith("t"):
        base = version_name[:-1]
        valid = (
            ["export PYTHON_BUILD_FREE_THREADING=1", 'source "${BASH_SOURCE[0]%t}"'],
            ["export PYTHON_BUILD_FREE_THREADING=1", f'source "$(dirname "${{BASH_SOURCE[0]}}")"/{base}'],
        )
    elif version_name.endswith("t-dev"):
        base = version_name[:-5] + "-dev"
        valid = (["export PYTHON_BUILD_FREE_THREADING=1", f'source "$(dirname "${{BASH_SOURCE[0]}}")"/{base}'],)
    else:
        return None
    return base if lines in valid else None


def parse_cpython_packages(definition_path: pathlib.Path, version_name: str) -> list[tuple[str, str, str]]:
    version = packaging.version.Version(version_name)
    expected_pkg = f"Python-{version_name}"
    packages: list[tuple[str, str, str]] = []
    for line in re.sub(r"\\\r?\n", "", definition_path.read_text(encoding="utf-8")).splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        for m in INSTALL_PACKAGE_RE.finditer(s):
            pkg = m.group("dq_pkg") or m.group("sq_pkg") or m.group("uq_pkg")
            raw_url = m.group("dq_url") or m.group("sq_url") or m.group("uq_url")
            if not (pkg.lower().startswith("python-") or "python.org/ftp/python" in raw_url.lower()):
                continue
            if pkg != expected_pkg:
                raise SigstoreVerificationError(f"{definition_path}: package {pkg!r} does not match {expected_pkg!r}")
            if "#" not in raw_url:
                raise SigstoreVerificationError(f"{definition_path}: missing #sha256 in {raw_url!r}")
            url, sha256 = raw_url.rsplit("#", 1)
            if not SHA256_RE.fullmatch(sha256):
                raise SigstoreVerificationError(f"Invalid SHA256 checksum: {sha256!r}")
            packages.append((pkg, validate_cpython_url(url, version=version), sha256))
    if not packages:
        raise SigstoreVerificationError(f"No CPython install_package entries found in {definition_path}")
    return packages


def verify_definition(
    version_name: str, *, share_dir: pathlib.Path = SHARE_DIR, session=None,
    run_cmd=subprocess.run, sleep_fn=time.sleep, verified_cache: set[str] | None = None,
) -> str:
    if not version_name or "/" in version_name or "\\" in version_name or version_name in (".", ".."):
        raise SigstoreVerificationError(f"Invalid version name: {version_name!r}")
    cache = verified_cache if verified_cache is not None else set()
    if version_name in cache:
        return "cached"
    definition_path = share_dir / version_name
    if not definition_path.is_file():
        raise SigstoreVerificationError(f"Definition file not found: {definition_path}")
    text = definition_path.read_text(encoding="utf-8")

    if version_name.endswith("-dev") and re.search(r"^\s*install_git\b", text, re.M) and not re.search(r'install_package\s+[\'"]?[Pp]ython-', text):
        logger.info("Skipping Sigstore verification for git branch definition %s", version_name)
        cache.add(version_name)
        return "skipped"
    if (target := _resolve_thunk(version_name, text)) is not None:
        logger.info("Resolving free-threaded thunk %s to %s", version_name, target)
        res = verify_definition(target, share_dir=share_dir, session=session, run_cmd=run_cmd, sleep_fn=sleep_fn, verified_cache=cache)
        cache.add(version_name)
        return res

    try:
        version = packaging.version.Version(version_name)
    except packaging.version.InvalidVersion as exc:
        raise SigstoreVerificationError(f"Cannot parse CPython version {version_name!r}: {exc}") from exc
    if str(version) != version_name:
        raise SigstoreVerificationError(f"Non-canonical CPython version name {version_name!r} (canonical: {version})")
    if get_release_manager(version) is None:
        logger.info("Skipping Sigstore verification for pre-Sigstore CPython %s", version_name)
        cache.add(version_name)
        return "skipped"

    for _, url, sha256 in parse_cpython_packages(definition_path, version_name):
        verify_artifact(version, url, sha256, session=session, run_cmd=run_cmd, sleep_fn=sleep_fn)
    cache.add(version_name)
    return "verified"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("versions", nargs="*", help="CPython definition names in share/python-build")
    parser.add_argument("--versions-json-env", help="Env var holding a JSON array of version names")
    parser.add_argument("--share-dir", type=pathlib.Path, default=SHARE_DIR)
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args(argv)
    logging.basicConfig(level=logging.DEBUG if args.verbose else logging.INFO, format="%(levelname)s: %(message)s")

    versions = list(args.versions)
    if args.versions_json_env:
        try:
            parsed = json.loads(os.environ[args.versions_json_env])
        except (KeyError, json.JSONDecodeError) as exc:
            logger.error("[VERIFICATION FAILED] Invalid %r env var: %s", args.versions_json_env, exc)
            return 1
        if not isinstance(parsed, list) or not all(isinstance(v, str) for v in parsed):
            logger.error("[VERIFICATION FAILED] %r must be a JSON string array", args.versions_json_env)
            return 1
        versions.extend(v for v in parsed if v)

    verified_cache: set[str] = set()
    exit_code = 0
    for version_name in versions:
        try:
            verify_definition(version_name, share_dir=args.share_dir, verified_cache=verified_cache)
        except SigstoreNetworkError as exc:
            logger.error("[NETWORK ERROR] %s: %s", version_name, exc)
            exit_code = 2
        except SigstoreVerificationError as exc:
            logger.error("[VERIFICATION FAILED] %s: %s", version_name, exc)
            exit_code = exit_code or 1
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
