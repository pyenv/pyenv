#!/usr/bin/env python3
"""Script to add CPython releases.

Checks the CPython download archives for new versions,
then writes a build script for any which do not exist locally,
saving it to plugins/python-build/share/python-build.

"""
import argparse
import dataclasses
import hashlib
import io
import itertools
import json
import logging
import operator
import os
import os.path
import pathlib
import pprint
import re
import shutil
import subprocess
import sys
import tempfile
import time
import typing
import urllib.parse

import jc
import more_itertools
import packaging.version
import requests
import requests_html
import sortedcontainers
import tqdm

logger = logging.getLogger(__name__)

CUTOFF_VERSION=packaging.version.Version('3.10')
EXCLUDED_VERSIONS= {
}

here = pathlib.Path(__file__).resolve()
OUT_DIR: pathlib.Path = here.parent.parent / "share" / "python-build"

AUTO_ADD_VERSION_REF_RE = re.compile(
    r"^(?P<object_id>[0-9a-f]{40,64})\t"
    r"refs/heads/auto_add_version/(?P<versions>\S+)$"
)
OPENSSL_RELEASE_TAG_RE = re.compile(
    r"^openssl-(?P<major>\d+)\.\d+(?:\.\d+)*(?:[a-z]+\d*)?$"
)

T_THUNK=\
'''export PYTHON_BUILD_FREE_THREADING=1
source "${BASH_SOURCE[0]%t}"
'''

CPYTHON_INSTALL_PACKAGE_RE = re.compile(
    r'\s*install_package\s+"(?P<package>Python-[^"\s]+)"\s+'
    r'"(?P<url>[^"\s]+)"(?:\s+.*\s+verify_py(?P<verify_py_suffix>\d+)(?:\s+.*)?)?$'
)
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
SIGSTORE_MAX_BUNDLE_BYTES = 1024 * 1024  # 1 MiB
SIGSTORE_REQUEST_TIMEOUT = 30
SIGSTORE_DOWNLOAD_RETRIES = 3
SIGSTORE_VERIFY_TIMEOUT = 120

# Official CPython Release Manager OIDC identities and issuers:
# https://www.python.org/downloads/metadata/sigstore/
SIGSTORE_RELEASE_MANAGERS: typing.Dict[typing.Tuple[int, int], typing.Tuple[str, str]] = {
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
SIGSTORE_MIN_VERSIONS: typing.Dict[typing.Tuple[int, int], packaging.version.Version] = {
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


def get_sigstore_release_manager(
    version: packaging.version.Version,
) -> typing.Optional[typing.Tuple[str, str]]:
    series = (version.major, version.minor)
    if series < (3, 7):
        return None
    min_ver = SIGSTORE_MIN_VERSIONS.get(series)
    if min_ver is not None and version < min_ver:
        return None
    if series not in SIGSTORE_RELEASE_MANAGERS:
        raise SigstoreVerificationError(
            f"No Sigstore release manager for CPython {version.major}.{version.minor}; "
            "update SIGSTORE_RELEASE_MANAGERS"
        )
    return SIGSTORE_RELEASE_MANAGERS[series]


def download_sigstore_bundle(
    tarball_url: str,
    *,
    session: typing.Optional[requests.Session] = None,
    sleep_fn: typing.Callable[[float], None] = time.sleep,
) -> bytes:
    bundle_url = f"{tarball_url}.sigstore"
    requester = session if session is not None else requests
    last_error: typing.Optional[Exception] = None
    for attempt in range(1, SIGSTORE_DOWNLOAD_RETRIES + 1):
        try:
            with requester.get(bundle_url, stream=True, timeout=SIGSTORE_REQUEST_TIMEOUT) as response:
                if 400 <= response.status_code < 500:
                    raise SigstoreNetworkError(f"HTTP {response.status_code} fetching {bundle_url}")
                response.raise_for_status()
                chunks = bytearray()
                for chunk in response.iter_content(chunk_size=8192):
                    chunks.extend(chunk)
                    if len(chunks) > SIGSTORE_MAX_BUNDLE_BYTES:
                        raise SigstoreNetworkError(
                            f"Sigstore bundle {bundle_url} exceeds {SIGSTORE_MAX_BUNDLE_BYTES} bytes"
                        )
                if not chunks:
                    raise SigstoreNetworkError(f"Empty Sigstore bundle from {bundle_url}")
                return bytes(chunks)
        except SigstoreNetworkError:
            raise
        except requests.RequestException as exc:
            last_error = exc
            if attempt < SIGSTORE_DOWNLOAD_RETRIES:
                logger.warning(
                    "Retrying %s (%d/%d): %s", bundle_url, attempt, SIGSTORE_DOWNLOAD_RETRIES, exc
                )
                sleep_fn(float(attempt))
    raise SigstoreNetworkError(
        f"Network error fetching {bundle_url} after {SIGSTORE_DOWNLOAD_RETRIES} attempts: {last_error}"
    ) from last_error


def verify_sigstore_artifact(
    version: packaging.version.Version,
    tarball_url: str,
    sha256: str,
    *,
    session: typing.Optional[requests.Session] = None,
    run_cmd=subprocess.run,
    sleep_fn: typing.Callable[[float], None] = time.sleep,
) -> bool:
    rm = get_sigstore_release_manager(version)
    if rm is None:
        logger.info("Skipping Sigstore verification for pre-Sigstore CPython %s", version)
        return False
    identity, oidc_issuer = rm
    if not SHA256_RE.fullmatch(sha256):
        raise SigstoreVerificationError(f"Invalid SHA256 checksum: {sha256!r}")
    bundle_bytes = download_sigstore_bundle(tarball_url, session=session, sleep_fn=sleep_fn)

    with tempfile.TemporaryDirectory() as tmpdir:
        bundle_path = pathlib.Path(tmpdir) / "artifact.sigstore"
        bundle_path.write_bytes(bundle_bytes)
        cmd = [
            sys.executable, "-m", "sigstore", "verify", "identity",
            "--bundle", str(bundle_path),
            "--cert-identity", identity,
            "--cert-oidc-issuer", oidc_issuer,
            f"sha256:{sha256}",
        ]
        try:
            proc = run_cmd(
                cmd, capture_output=True, text=True, encoding="utf-8", errors="replace",
                check=False, timeout=SIGSTORE_VERIFY_TIMEOUT,
            )
        except (OSError, subprocess.SubprocessError) as exc:
            raise SigstoreVerificationError(f"Failed to run sigstore for {tarball_url}: {exc}") from exc

    if proc.returncode != 0:
        details = (proc.stderr or proc.stdout or "").strip()
        if any(h in details.lower() for h in ("tuf", "connectionerror", "timed out", "max retries")):
            raise SigstoreNetworkError(f"Sigstore trust-root network error for {tarball_url}: {details}")
        raise SigstoreVerificationError(
            f"Sigstore verification failed for {tarball_url} "
            f"(identity={identity}, issuer={oidc_issuer}, sha256={sha256}): {details}"
        )
    logger.info("Verified Sigstore signature for %s (identity=%s)", tarball_url, identity)
    return True


def parse_cpython_artifacts(definition_path: pathlib.Path) -> typing.List[typing.Tuple[str, str]]:
    text = re.sub(r"\\\r?\n", " ", definition_path.read_text(encoding="utf-8"))
    artifacts: typing.List[typing.Tuple[str, str]] = []
    for line in text.splitlines():
        m = CPYTHON_INSTALL_PACKAGE_RE.match(line)
        if not m:
            continue
        raw_url = m.group("url")
        if "#" not in raw_url:
            raise SigstoreVerificationError(f"{definition_path}: missing #sha256 in {raw_url!r}")
        url, sha256 = raw_url.rsplit("#", 1)
        if not SHA256_RE.fullmatch(sha256):
            raise SigstoreVerificationError(f"Invalid SHA256 checksum: {sha256!r}")
        artifacts.append((url, sha256))
    if not artifacts:
        raise SigstoreVerificationError(f"No CPython install_package entries found in {definition_path}")
    return artifacts


def verify_definition_sigstore(
    version_name: str,
    *,
    out_dir: typing.Optional[pathlib.Path] = None,
    session: typing.Optional[requests.Session] = None,
    run_cmd=subprocess.run,
    sleep_fn: typing.Callable[[float], None] = time.sleep,
    verified_cache: typing.Optional[typing.Set[str]] = None,
) -> str:
    if not version_name or "/" in version_name or "\\" in version_name or version_name in (".", ".."):
        raise SigstoreVerificationError(f"Invalid version name: {version_name!r}")
    cache = verified_cache if verified_cache is not None else set()
    if version_name in cache:
        return "cached"
    base_dir = OUT_DIR if out_dir is None else out_dir
    definition_path = base_dir / version_name
    if not definition_path.is_file():
        raise SigstoreVerificationError(f"Definition file not found: {definition_path}")
    text = definition_path.read_text(encoding="utf-8")

    if (
        version_name.endswith("-dev")
        and re.search(r"^\s*install_git\b", text, re.M)
        and not re.search(r'^\s*install_package\s+"Python-', text, re.M)
    ):
        logger.info("Skipping Sigstore verification for git branch definition %s", version_name)
        cache.add(version_name)
        return "skipped"

    if (version_name.endswith("t") or version_name.endswith("t-dev")) and not re.search(
        r'^\s*install_package\s+"Python-', text, re.M
    ) and re.search(r"^\s*source\s+", text, re.M):
        target = version_name[:-5] + "-dev" if version_name.endswith("t-dev") else version_name[:-1]
        logger.info("Resolving free-threaded thunk %s to %s", version_name, target)
        res = verify_definition_sigstore(
            target, out_dir=base_dir, session=session, run_cmd=run_cmd,
            sleep_fn=sleep_fn, verified_cache=cache,
        )
        cache.add(version_name)
        return res

    try:
        version = packaging.version.Version(version_name)
    except packaging.version.InvalidVersion as exc:
        raise SigstoreVerificationError(f"Cannot parse CPython version {version_name!r}: {exc}") from exc
    if get_sigstore_release_manager(version) is None:
        logger.info("Skipping Sigstore verification for pre-Sigstore CPython %s", version_name)
        cache.add(version_name)
        return "skipped"

    for url, sha256 in parse_cpython_artifacts(definition_path):
        verify_sigstore_artifact(version, url, sha256, session=session, run_cmd=run_cmd, sleep_fn=sleep_fn)
    cache.add(version_name)
    return "verified"


def verify_versions(
    versions: typing.Sequence[str],
    *,
    versions_json_env: typing.Optional[str] = None,
    out_dir: typing.Optional[pathlib.Path] = None,
) -> int:
    all_versions = list(versions)
    if versions_json_env:
        try:
            parsed = json.loads(os.environ[versions_json_env])
        except (KeyError, json.JSONDecodeError) as exc:
            logger.error("[VERIFICATION FAILED] Invalid %r env var: %s", versions_json_env, exc)
            return 1
        if not isinstance(parsed, list) or not all(isinstance(v, str) for v in parsed):
            logger.error("[VERIFICATION FAILED] %r must be a JSON string array", versions_json_env)
            return 1
        all_versions.extend(v for v in parsed if v)

    base_dir = OUT_DIR if out_dir is None else out_dir
    verified_cache: typing.Set[str] = set()
    exit_code = 0
    with requests.Session() as session:
        for version_name in all_versions:
            try:
                verify_definition_sigstore(
                    version_name, out_dir=base_dir, session=session, verified_cache=verified_cache
                )
            except SigstoreNetworkError as exc:
                logger.error("[NETWORK ERROR] %s: %s", version_name, exc)
                exit_code = 2
            except SigstoreVerificationError as exc:
                logger.error("[VERIFICATION FAILED] %s: %s", version_name, exc)
                exit_code = exit_code or 1
    return exit_code


def adapt_script(version: packaging.version.Version,
                 previous_version: packaging.version.Version) -> typing.Union[pathlib.Path, None]:

    previous_version_path = OUT_DIR.joinpath(str(previous_version))

    with previous_version_path.open("r", encoding='utf-8') as f:
        script = f.readlines()
    result = io.StringIO()
    for line in script:
        if (m := CPYTHON_INSTALL_PACKAGE_RE.match(line)) and m.group('verify_py_suffix'):
            existing_url_path = urllib.parse.urlparse(m.group('url')).path
            try:
                matched_download = more_itertools.one(
                    item for item in VersionDirectory.available[version].downloads
                    if existing_url_path.endswith(item.extension))
            except ValueError:
                logger.error(f'Cannot match existing URL path\'s {existing_url_path} extension '
                             f'to available downloads {VersionDirectory.available[version].downloads}')
                return
            new_package_name, new_package_url = matched_download.package_name, matched_download.url
            new_package_hash = Url.sha256_url(new_package_url, VersionDirectory.session)
            try:
                verify_sigstore_artifact(
                    version,
                    new_package_url,
                    new_package_hash,
                    session=VersionDirectory.session,
                )
            except SigstoreError as exc:
                logger.error(f"Sigstore verification failed for {new_package_url}: {exc}")
                return None

            verify_py_suffix = str(version.major)+str(version.minor)

            line = Re.sub_groups(m,
                                 package=new_package_name,
                                 url=new_package_url+'#'+new_package_hash,
                                 verify_py_suffix=verify_py_suffix)

        elif m:=re.match(r'\s*install_package\s+'
                         r'"(?P<package>openssl-(?P<openssl_major>\d+)\.\S+)"\s+'
                         r'"(?P<url>\S+)"\s.*$',
                         line):
            item = VersionDirectory.openssl.get_store_latest_release(
                int(m.group('openssl_major'))
            )

            line = Re.sub_groups(m,
                               package=item.package_name,
                               url=item.url + '#' + item.hash)

        elif m:=re.match(r'\s*install_package\s+"(?P<package>readline-\S+)"\s+'
                       r'"(?P<url>\S+)"\s.*$',
                         line):
            item = VersionDirectory.readline.get_store_latest_release()

            line = Re.sub_groups(m,
                                 package=item.package_name,
                                 url=item.url + '#' + item.hash)

        result.write(line)

    result_path = OUT_DIR.joinpath(str(version))
    logger.info(f"Writing {result_path}")
    result_path.write_text(result.getvalue(), encoding='utf-8')
    result.close()

    return result_path

def add_version(version: packaging.version.Version):

    previous_version = VersionDirectory.existing.pick_previous_version(version).version

    is_prerelease_upgrade = previous_version.major==version.major\
            and previous_version.minor==version.minor\
            and previous_version.micro==version.micro

    logger.info(f"Adding {version} based on {previous_version}"
                + (" (prerelease upgrade)" if is_prerelease_upgrade else ""))

    VersionDirectory.available.get_store_available_source_downloads(version)

    new_path = adapt_script(version,
                 previous_version)
    if not new_path:
        return False
    VersionDirectory.existing.append(_CPythonExistingScriptInfo(version,str(new_path)))

    handle_version_patches(version, previous_version, is_prerelease_upgrade)

    cleanup_prerelease_upgrade(is_prerelease_upgrade, previous_version, version)

    handle_t_thunks(version, previous_version, is_prerelease_upgrade)

    print(version)
    return True


def handle_version_patches(
        version: packaging.version.Version,
        previous_version: packaging.version.Version,
        is_prerelease_upgrade: bool)\
        -> None:
    if (previous_version.major, previous_version.minor) != (version.major, version.minor):
        return

    patches_dir = OUT_DIR / "patches"
    previous_patches = patches_dir / str(previous_version)
    if not previous_patches.exists():
        return

    new_patches = patches_dir / str(version)
    if is_prerelease_upgrade:
        logger.info(f"Git moving patches from {previous_version} to {version}")
        subprocess.check_call((
            "git", "-C", OUT_DIR, "mv",
            f"patches/{previous_version}",
            f"patches/{version}",
        ))
    else:
        logger.info(f"Copying patches from {previous_version} to {version}")
        shutil.copytree(previous_patches, new_patches)

    # Subdir rename as a separate step from upper dir copying/moving
    # in case there are patches for dependency packages as well
    previous_package_patches = new_patches / f"Python-{previous_version}"
    new_package_patches = new_patches / f"Python-{version}"
    if is_prerelease_upgrade:
        subprocess.check_call((
            "git", "-C", OUT_DIR, "mv",
            f"patches/{version}/Python-{previous_version}",
            f"patches/{version}/Python-{version}",
        ))
    else:
        previous_package_patches.rename(new_package_patches)

    if uses_t_thunks(previous_version) and is_prerelease_upgrade:
        (patches_dir / f"{previous_version}t").unlink(missing_ok=True)
    if uses_t_thunks(version):
        (patches_dir / f"{version}t").symlink_to(
            str(version), target_is_directory=True
        )


def cleanup_prerelease_upgrade(
        is_prerelease_upgrade: bool,
        previous_version: packaging.version.Version,
        new_version: packaging.version.Version)\
        -> None:
    if not is_prerelease_upgrade:
        return

    previous_version_filename = str(previous_version)
    new_version_filename = str(new_version)
    new_version_path = OUT_DIR / new_version_filename

    logger.info(f'Git moving {previous_version_filename} '
                f'to {new_version_filename} (preserving new data)')

    data = new_version_path.read_text()
    new_version_path.unlink()

    subprocess.check_call(("git","-C",OUT_DIR,
                           "mv",
                           previous_version_filename,
                           new_version_filename))

    new_version_path.write_text(data)

    del VersionDirectory.existing[previous_version]


def handle_t_thunks(version, previous_version, is_prerelease_upgrade):
    if not uses_t_thunks(version):
        return

    # an old thunk may have older version-specific code
    # so it's safer to write a known version-independent template
    thunk_name = (str(version) + "t")
    thunk_path = OUT_DIR / thunk_name
    previous_thunk_name = str(previous_version) + "t"
    if is_prerelease_upgrade:
        logger.info(f"Git moving {previous_thunk_name} to {thunk_name}")
        subprocess.check_call(("git","-C",OUT_DIR,
                              "mv",
                              previous_thunk_name,
                              thunk_name))

    logger.info(f"Writing {thunk_path}")
    thunk_path.write_text(T_THUNK, encoding='utf-8')


def uses_t_thunks(version: packaging.version.Version) -> bool:
    return (version.major, version.minor) >= (3, 13)


Arguments: argparse.Namespace

def main(argv=None):
    global Arguments
    Arguments = parse_args(argv)
    logging.basicConfig(level=logging.DEBUG if Arguments.verbose else logging.INFO)

    if Arguments.verify is not None or Arguments.versions_json_env:
        return verify_versions(
            Arguments.verify or (),
            versions_json_env=Arguments.versions_json_env,
        )

    cached_session=requests_html.HTMLSession()
    global VersionDirectory
    VersionDirectory = _VersionDirectory(cached_session)

    VersionDirectory.existing.populate()
    VersionDirectory.available.populate()

    # Prereleases are placed under the same directory as the corresponding release.
    # So until we know the release is out, its directory is a potential prerelease directory.
    # Normally, prereleases are only made for initial releases (x.y.0) --
    # but rarely, they may make them for other releases (e.g. 3.14.5).
    for release in (v for v in frozenset(VersionDirectory.available.keys())     #refining alters the
                                                                                #corresponding directory key
                                                                                #which breaks iteration
                                                                                #over the directory --
                                                                                #so have to iterate over a copy
                            if v not in VersionDirectory.existing):
        VersionDirectory.available.get_store_available_source_downloads(release, True)
        del release

    # Excluding versions for which there already are PRs.
    # This will prevent us from using advanced features of
    # peter-evans/create-pull-request Github Action
    # like updating a PR and closing a superseded PR
    # but we don't really need them as of this writing.
    versions_to_add = sorted(
        VersionDirectory.available.keys()
        - VersionDirectory.existing.keys()
        - get_pending_versions()
    )

    logger.info("Versions to add:\n"+pprint.pformat(versions_to_add))
    added = False
    failed = False
    for version_to_add in versions_to_add:
        if add_version(version_to_add):
            added = True
        else:
            failed = True
    if failed:
        return 2
    return int(not added)


def get_pending_versions() -> typing.Set[packaging.version.Version]:
    ls_remote = subprocess.check_output(
        ("git", "-C", OUT_DIR, "ls-remote", "origin",
         "refs/heads/auto_add_version/*"),
        text=True,
        timeout=30,
    )

    pending_versions = set()
    for line in ls_remote.splitlines():
        if not (match := AUTO_ADD_VERSION_REF_RE.fullmatch(line)):
            raise ValueError(f"Unexpected git ls-remote output line: {line!r}")
        pending_versions.update(
            packaging.version.Version(version)
            for version in match.group("versions").split("_")
        )
    return pending_versions


def parse_args(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "-d", "--dry-run", action="store_true",
        help="Do not write scripts, just report them to stdout",
    )
    parser.add_argument(
        "-v", "--verbose", action="store_true", default=0,
        help="Increase verbosity of logging",
    )
    parser.add_argument(
        "--verify", nargs="*", metavar="VERSION",
        help="Verify Sigstore signatures for existing CPython definition scripts instead of adding versions",
    )
    parser.add_argument(
        "--versions-json-env",
        help="With --verify, read additional version names from a JSON array in this env var",
    )
    parsed = parser.parse_args(argv)
    return parsed


T = typing.TypeVar('T', bound=object)

K = typing.TypeVar('K', bound=typing.Hashable)

class KeyedList(typing.List[T], typing.Mapping[K, T]):
    key_field: str
    item_init: typing.Callable[..., T] = None

    def __init__(self, seq: typing.Union[typing.Iterable[T], None] = None):
        super().__init__()
        self._map = {}
        if seq is not None:
            self.__iadd__(seq)

    # read

    def __getitem__(self, key: K) -> T:
        return self._map[key]

    def __contains__(self, key: K):
        return key in self._map

    def keys(self) -> typing.AbstractSet[K]:
        return self._map.keys()

    # write

    def append(self, item: T) -> None:
        key = self._getkey(item)
        if key in self:
            raise ValueError(f"Key '{key:r}' already present")
        super().append(item)
        self._map[key] = item

    def __iadd__(self, other: typing.Iterable[T]):
        for item in other:
            self.append(item)
        return self

    def __delitem__(self, key: K):
        super().remove(self[key])
        del self._map[key]

    def clear(self):
        super().__delitem__(slice(None,None))
        self._map.clear()

    # read-write

    def get_or_create(self, key: K, **kwargs):
        try:
            return self[key]
        except KeyError as e:
            if self.item_init is None:
                raise AttributeError("'item_init' must be set to use automatic item creation") from e
            kwargs[self.key_field] = key
            item = self.item_init(**kwargs)
            self.append(item)
            return item

    # info

    def __repr__(self):
        return self.__class__.__name__ + "([" + ", ".join(repr(i) for i in self) + "])"

    # private

    def _getkey(self, item: T) -> K:
        return getattr(item, self.key_field)

del T, K

@dataclasses.dataclass(frozen=True)
class _CPythonAvailableVersionDownloadInfo:
    extension: str
    package_name: str
    url: str

class _CPythonAvailableVersionDownloadsDirectory(KeyedList[_CPythonAvailableVersionDownloadInfo, str]):
    key_field = "extension"


@dataclasses.dataclass(frozen=True)
class _CPythonAvailableVersionInfo:
    version: packaging.version.Version
    download_page_url: str
    downloads: _CPythonAvailableVersionDownloadsDirectory = dataclasses.field(
        default_factory=lambda:_CPythonAvailableVersionDownloadsDirectory()
    )


class CPythonAvailableVersionsDirectory(KeyedList[_CPythonAvailableVersionInfo, packaging.version.Version]):
    key_field = "version"
    _session: requests.Session
    item_init = _CPythonAvailableVersionInfo

    def __init__(self, session: requests.Session, seq=None):
        super().__init__(seq)
        self._session = session

    def populate(self):
        """
        Fetch remote versions
        """
        logger.info("Fetching available CPython versions")
        for name, url in DownloadPage.enum_download_entries(
                "https://www.python.org/ftp/python/",
                r'^(\d+.*)/$', self._session,
                make_name= lambda m: m.group(1)
        ):
            v = packaging.version.Version(name)
            if v < CUTOFF_VERSION or v in EXCLUDED_VERSIONS:
                continue
            logger.debug(f'Available version: {name} ({v}), {url}')
            self.append(_CPythonAvailableVersionInfo(
                v,
                url
            ))

    def get_store_available_source_downloads(self, version, refine_mode=False):
        entry = self[version]
        if entry.downloads:
            #already retrieved
            return
        additional_versions_found =\
            CPythonAvailableVersionsDirectory(self._session) if refine_mode else None
        exact_download_found = False
        for name, url in DownloadPage.enum_download_entries(
                entry.download_page_url,
                r'Python-.*\.(tar\.xz|tgz)$',
                self._session):
            m = re.match(r'(?P<package>Python-(?P<version>.*))\.(?P<extension>tar\.xz|tgz)$', name)

            download_version = packaging.version.Version(m.group("version"))
            if download_version != version:
                if not refine_mode:
                    logger.warning(f"Ignoring download {name} ({download_version}) "
                                     f"for {version} at page {entry.download_page_url}")
                    continue
                entry_to_fill = additional_versions_found.get_or_create(
                    download_version,
                    download_page_url=entry.download_page_url
                )
            else:
                exact_download_found = True
                entry_to_fill = entry

            entry_to_fill.downloads.append(_CPythonAvailableVersionDownloadInfo(
                m.group("extension"), m.group('package'), url
            ))

        # XXX: Exact download not found in non-refine mode never happens now
        # 'cuz we first call the function in refine mode.
        # Decide what's best to do if it starts to after a logic change.
        if not exact_download_found and refine_mode:
            actual_version = max(additional_versions_found.keys())
            logger.debug(f"Refining available version {version} to {actual_version}")
            del self[version]

            self.append(
                additional_versions_found[
                    actual_version
                ])


class _CPythonExistingScriptInfo(typing.NamedTuple):
    version: packaging.version.Version
    filename: str

class CPythonExistingScriptsDirectory(KeyedList[_CPythonExistingScriptInfo, packaging.version.Version]):
    key_field = "version"
    _filename_pattern = r'^\d+\.\d+(?:(t?)(-\w+)|(.\d+((?:a|b|rc)\d)?(t?)))$'

    def populate(self):
        """
        Enumerate existing installation scripts in share/python-build/ by pattern
        """
        logger.info(f"Enumerating existing versions in {OUT_DIR}")
        for entry_name in (p.name for p in OUT_DIR.iterdir() if p.is_file()):
            if (not (m := re.match(self._filename_pattern, entry_name))
                    or m.group(1) == 't' or m.group(5) == 't'):
                continue
            try:
                v = packaging.version.Version(entry_name)
                if v < CUTOFF_VERSION:
                    continue
                # branch tip scripts are different from release scripts and thus unusable as a pattern
                if v.dev is not None:
                    continue
                logger.debug(f"Existing version {v}")

                self.append(_CPythonExistingScriptInfo(v, entry_name))

            except ValueError as e:
                logger.error(f"Unable to parse existing version {entry_name}: {e}")

    def pick_previous_version(self,
                              version: packaging.version.Version) \
            -> _CPythonExistingScriptInfo:
        return max(v for v in self if v.version < version)


class _OpenSSLVersionInfo(typing.NamedTuple):
    version: packaging.version.Version
    package_name: str
    url: str
    hash: str

class OpenSSLVersionsDirectory(KeyedList[_OpenSSLVersionInfo, packaging.version.Version]):
    key_field = "version"

    def get_store_latest_release(self, major: int) \
            -> _OpenSSLVersionInfo:
        matching = [
            release for release in self
            if release.version.major == major
        ]
        if matching:
            return max(matching, key=lambda release: release.version)

        url = "https://api.github.com/repos/openssl/openssl/releases"
        while url:
            response = Requests.get(url)
            matching = [
                release
                for release in response.json()
                if not release['draft']
                and not release['prerelease']
                and (match := OPENSSL_RELEASE_TAG_RE.fullmatch(
                    release['tag_name']
                ))
                and int(match.group('major')) == major
            ]
            if matching:
                j_release = matching[0]
                break
            url = response.links.get('next', {}).get('url')
        else:
            raise ValueError(f"No OpenSSL {major}.x release found")

        # noinspection PyTypeChecker
        # urlparse can parse str as well as bytes
        shasum_url = more_itertools.one(
            asset['browser_download_url']
            for asset in j_release['assets']
            if urllib.parse.urlparse(asset['browser_download_url']).path.split('/')[-1].endswith('.sha256')
        )
        shasum_text = Requests.get(shasum_url).text
        shasum_data = jc.parse("hashsum", shasum_text, quiet=True)[0]
        package_hash, package_filename = shasum_data["hash"], shasum_data["filename"]
        del shasum_data, shasum_text, shasum_url

        # OpenSSL Github repo has tag names "openssl-<version>" as of this writing like we need
        # but let's not rely on that
        # splitext doesn't work with a chained extension, it only splits off the last one
        package_name, package_version_str = re.match(r"([^-]+-(.*?))\.\D", package_filename).groups()
        package_version = packaging.version.Version(package_version_str)

        package_url = more_itertools.one(
            asset['browser_download_url']
            for asset in j_release['assets']
            if urllib.parse.urlparse(asset['browser_download_url']).path.split('/')[-1] == package_filename
        )

        result = _OpenSSLVersionInfo(package_version, package_name, package_url, package_hash)
        self.append(result)

        return result


class _ReadlineVersionInfo(typing.NamedTuple):
    version : packaging.version.Version
    package_name : str
    url : str
    hash : str

class ReadlineVersionsDirectory(KeyedList[_ReadlineVersionInfo, packaging.version.Version]):
    key_field = "version"

    def get_store_latest_release(self):
        if not self:
            self._store_latest_release()
        return self._latest_release()

    def _store_latest_release(self):
        candidates = ReadlineVersionsDirectory()

        pattern = r'(?P<package_name>readline-(?P<version>\d+(?:\.\d+)+)).tar\.gz$'
        for name, url in DownloadPage.enum_download_entries(
                'https://ftpmirror.gnu.org/readline/', pattern, VersionDirectory.session):
            m = re.match(pattern, name)
            version = packaging.version.Version(m.group('version'))
            candidates.append(_ReadlineVersionInfo(
                version,
                m.group('package_name'),
                url,
                ""
            ))
        max_item = candidates._latest_release()
        hash_ = Url.sha256_url(max_item.url, VersionDirectory.session)

        permalink = 'https://ftpmirror.gnu.org/readline/' +\
              os.path.basename(urllib.parse.urlparse(max_item.url).path)

        result = _ReadlineVersionInfo(
            max_item.version,
            max_item.package_name,
            permalink,
            hash_)
        self.append(result)

        return result

    def _latest_release(self):
        return self[max(self.keys())]

class _VersionDirectory:
    def __init__(self, session):
        self.existing = CPythonExistingScriptsDirectory()
        self.available = CPythonAvailableVersionsDirectory(session)
        self.openssl = OpenSSLVersionsDirectory()
        self.readline = ReadlineVersionsDirectory()
        self.session = session
VersionDirectory : _VersionDirectory

class DownloadPage:
    class _DownloadPageEntry(typing.NamedTuple):
        name: str
        url: str

    @classmethod
    def enum_download_entries(cls, url, pattern, session=None,
                              make_name = lambda m: m.string ) \
            -> typing.Generator[_DownloadPageEntry, None, None]:
        """
        Enum download entries in a standard Apache directory page
        (incl. CPython download page https://www.python.org/ftp/python/)
        or a GNU mirror directory page
        (https://ftpmirror.gnu.org/<package>/ destinations)
        """
        if session is None:
            session = requests_html.HTMLSession()
        response = session.get(url, timeout=30)
        response.raise_for_status()
        page = response.html
        table = page.find("pre", first=True)
        # some GNU mirrors format entries as a table
        # (e.g. https://mirrors.ibiblio.org/gnu/readline/)
        if table is None:
            table = page.find("table", first=True)
        links = table.find("a")
        for link in links:
            href = link.attrs['href']
            # CPython entries are directories
            name = link.text
            # skip directory entries
            if not (m:=re.match(pattern, name)):
                continue
            name = make_name(m)
            yield cls._DownloadPageEntry(name, urllib.parse.urljoin(response.url, href))


class Re:
    @dataclasses.dataclass
    class _interval:
        group: typing.Union[int, str, None]
        start: int
        end: int
    @staticmethod
    def sub_groups(match: re.Match,
                   /, *args: [typing.AnyStr],
                   **kwargs: [typing.AnyStr])\
            -> typing.AnyStr:
        repls={i:repl for i,repl in enumerate(args) if repl is not None}
        repls.update({n:repl for n,repl in kwargs.items() if repl is not None})

        intervals: sortedcontainers.SortedList[Re._interval]=\
            sortedcontainers.SortedKeyList(key=operator.attrgetter("start","end"))

        for group_id in itertools.chain(range(1,len(match.groups())), match.groupdict().keys()):
            if group_id not in repls:
                continue
            if match.start(group_id) == -1:
                continue
            intervals.add(Re._interval(group_id,match.start(group_id),match.end(group_id)))
        del group_id

        last_interval=Re._interval(None,0,0)
        result=""
        for interval in intervals:
            if interval.start < last_interval.end:
                raise ValueError(f"Cannot replace intersecting matches "
                                 f"for groups {last_interval.group} and {interval.group} "
                                 f"(position {interval.start})")
            if interval.end == interval.start and \
                    last_interval.start == last_interval.end == interval.start:
                raise ValueError(f"Cannot replace consecutive zero-length matches "
                                 f"for groups {last_interval.group} and {interval.group} "
                                 f"(position {interval.start})")

            result+=match.string[last_interval.end:interval.start]+repls[interval.group]
            last_interval = interval
        result+=match.string[last_interval.end:]

        return result

class Url:
    @staticmethod
    def sha256_url(url, session=None):
        if session is None:
            session = requests_html.HTMLSession()
        logger.info(f"Downloading and computing hash of {url}")
        h=hashlib.sha256()
        r=session.get(url,stream=True,timeout=30)
        total_bytes=int(r.headers.get('content-length',0)) or float('inf')
        with tqdm.tqdm(total=total_bytes, unit='B', unit_scale=True, unit_divisor=1024) as t:
            for c in r.iter_content(1024):
                t.update(len(c))
                h.update(c)
        return h.hexdigest()

class Requests:
    @staticmethod
    def get(url: str) -> requests.Response:
        response = requests.get(url, timeout=30)
        response.raise_for_status()
        return response


if __name__ == "__main__":
    #sys.excepthook seems to have no effect in Github Actions
    try:
        sys.exit(main())
    except Exception:
        logging.exception("Unhandled exception occurred")
        sys.exit(2)
