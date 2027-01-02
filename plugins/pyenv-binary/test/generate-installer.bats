#!/usr/bin/env bats

load test_helper

create_meta() {
  local os="${1-Linux}"
  local arch="${2-x86_64}"
  local libc="${3-glibc 2.17}"
  local build_prefix="${4-}"
  local archive="${BATS_TEST_TMPDIR}/3.12.7.tar.gz"
  local meta="${BATS_TEST_TMPDIR}/sample.meta"

  rm -rf "${BATS_TEST_TMPDIR}/archive"
  mkdir -p "${BATS_TEST_TMPDIR}/archive/3.12.7/bin"
  printf '#!/bin/sh\n' > "${BATS_TEST_TMPDIR}/archive/3.12.7/bin/python"
  chmod +x "${BATS_TEST_TMPDIR}/archive/3.12.7/bin/python"
  tar -C "${BATS_TEST_TMPDIR}/archive" -czf "$archive" 3.12.7

  {
    echo "version=3.12.7"
    echo "os=${os}"
    echo "arch=${arch}"
    [ -z "$libc" ] || echo "libc=${libc}"
    [ -z "$build_prefix" ] || echo "build_prefix=${build_prefix}"
    echo "archive=${archive##*/}"
  } > "$meta"
  echo "$meta"
}

@test "completion lists the options" {
  run pyenv-binary-generate-installer --complete
  assert_success "--archive-url
-o"
}

@test "fails with no arguments" {
  create_stub pyenv-help "echo usage"
  run pyenv-binary-generate-installer
  assert_failure "usage"
}

@test "fails without an archive url" {
  create_stub pyenv-help "echo usage"
  run pyenv-binary-generate-installer "$(create_meta)"
  assert_failure "usage"
}

@test "fails when --archive-url has no value" {
  run pyenv-binary-generate-installer "$(create_meta)" --archive-url
  assert_failure "pyenv-binary: --archive-url needs a value"
}

@test "rejects a second positional argument" {
  run pyenv-binary-generate-installer "$(create_meta)" extra --archive-url http://x/a.tar.gz
  assert_failure "pyenv-binary: unexpected argument \`extra'"
}

@test "fails for a metadata file that cannot be read" {
  run pyenv-binary-generate-installer /no/such.meta --archive-url http://x/a.tar.gz
  assert_failure
}

@test "fails when macOS metadata is missing the build prefix" {
  run pyenv-binary-generate-installer "$(create_meta Darwin arm64 '')" \
    --archive-url http://x/a.tar.gz
  assert_failure "pyenv-binary: metadata is missing \`build_prefix'"
}

@test "quotes the macOS build prefix in the generated definition" {
  local out="${BATS_TEST_TMPDIR}/definition"
  pyenv-binary-generate-installer \
    "$(create_meta Darwin arm64 '' '/build prefix/$name')" \
    --archive-url http://example.com/a.tar.gz -o "$out"

  run grep '^BUILD_PREFIX=' "$out"
  assert_success 'BUILD_PREFIX=/build\ prefix/\$name'
}

@test "fails when required metadata is missing" {
  local field meta
  for field in version os arch archive; do
    meta="$(create_meta)"
    #cannot use -i: GNU sed requires -i[suf], BSD sed required -i <suf>
    sed "/^${field}=/d" "$meta" > "${meta}.tmp"; mv "${meta}"{.tmp,}

    run pyenv-binary-generate-installer "$meta" --archive-url http://x/a.tar.gz
    assert_failure "pyenv-binary: metadata is missing \`${field}'"
  done
}

@test "fails when Linux metadata is missing libc" {
  run pyenv-binary-generate-installer "$(create_meta Linux x86_64 '')" \
    --archive-url http://x/a.tar.gz
  assert_failure "pyenv-binary: metadata is missing \`libc'"
}

@test "refuses a host whose glibc is older than the archive" {
  local out="${BATS_TEST_TMPDIR}/definition"
  pyenv-binary-generate-installer "$(create_meta Linux x86_64 'glibc 99.0')" \
    --archive-url http://example.com/a.tar.gz -o "$out"
  create_stub uname 'case "$1" in -s) echo Linux;; -m) echo x86_64;; esac'
  create_stub getconf 'echo "glibc 2.31"'

  run bash "$out"
  assert_failure "pyenv-binary: archive needs glibc 99.0 or newer, but this system has 2.31"
}

@test "checks required libraries in the FreeBSD ldconfig cache" {
  local out="${BATS_TEST_TMPDIR}/definition"
  local meta="$(create_meta FreeBSD amd64 '')"
  printf 'dep=libc.so.7\ndep=libmissing.so.1\n' >> "$meta"
  pyenv-binary-generate-installer "$meta" \
    --archive-url http://example.com/a.tar.gz -o "$out"
  create_stub uname 'case "$1" in -s) echo FreeBSD;; -m) echo amd64;; esac'
  create_stub ldconfig '[ "$1" = "-r" ] && echo "0:-lc.7=>/lib/libc.so.7"'

  run bash "$out"
  assert_failure "pyenv-binary: missing required system libraries: libmissing.so.1"
}

@test "checks for patchelf before installing the archive" {
  local out="${BATS_TEST_TMPDIR}/definition"
  pyenv-binary-generate-installer "$(create_meta)" \
    --archive-url http://example.com/a.tar.gz -o "$out"
  create_stub uname 'case "$1" in -s) echo Linux;; -m) echo x86_64;; esac'
  create_stub getconf 'echo "glibc 2.31"'

  PATH="$(path_without patchelf)" run bash "$out"
  assert_failure "pyenv-binary: need patchelf to relocate the binary"
}

@test "checks for otool before installing a macOS archive" {
  local out="${BATS_TEST_TMPDIR}/definition"
  pyenv-binary-generate-installer \
    "$(create_meta Darwin arm64 '' /build/3.12.7)" \
    --archive-url http://example.com/a.tar.gz -o "$out"
  create_stub uname 'case "$1" in -s) echo Darwin;; -m) echo arm64;; esac'
  create_path_executable install_name_tool true

  PATH="$(path_without otool)" run bash "$out"
  assert_failure "pyenv-binary: need otool to relocate the binary"
}

@test "checks for install_name_tool before installing a macOS archive" {
  local out="${BATS_TEST_TMPDIR}/definition"
  pyenv-binary-generate-installer \
    "$(create_meta Darwin arm64 '' /build/3.12.7)" \
    --archive-url http://example.com/a.tar.gz -o "$out"
  create_stub uname 'case "$1" in -s) echo Darwin;; -m) echo arm64;; esac'
  create_path_executable otool true

  PATH="$(path_without install_name_tool)" run bash "$out"
  assert_failure "pyenv-binary: need install_name_tool to relocate the binary"
}

@test "the generated macOS definition preserves both relocation arguments" {
  local archive="${BATS_TEST_TMPDIR}/3.12.7.tar.gz"
  local cache="${BATS_TEST_TMPDIR}/cache"
  local definition="${BATS_TEST_TMPDIR}/definition"
  local prefix="${BATS_TEST_TMPDIR}/install"
  pyenv-binary-generate-installer \
    "$(create_meta Darwin arm64 '' '/build prefix/$name')" \
    --archive-url http://example.com/3.12.7.tar.gz -o "$definition"
  mkdir -p "$cache"
  cp "$archive" "${cache}/Python-3.12.7-binary.tar.gz"
  create_stub pyenv 'printf "argc=%s\narg1=%s\narg2=%s\narg3=%s\narg4=%s\n" "$#" "$1" "$2" "$3" "$4"'
  create_stub uname 'case "$1" in -s) echo Darwin;; -m) echo arm64;; esac'
  create_stub sw_vers 'echo 15.5'
  create_stub ldconfig true
  create_path_executable otool true
  create_path_executable install_name_tool true

  PYTHON_BUILD_CACHE_PATH="$cache" run \
    "${BATS_TEST_DIRNAME}/../../python-build/bin/python-build" "$definition" "$prefix"
  assert_success
  assert_line "argc=4"
  assert_line "arg1=binary"
  assert_line "arg2=relocate"
  assert_line "arg3=${prefix}"
  assert_line 'arg4=/build prefix/$name'
  assert_line "Installed Python-3.12.7-binary to ${prefix}"
}

@test "fails when the archive is not beside the metadata" {
  local meta="$(create_meta)"
  rm "${BATS_TEST_TMPDIR}/3.12.7.tar.gz"

  run pyenv-binary-generate-installer "$meta" --archive-url http://x/a.tar.gz
  assert_failure "pyenv-binary: cannot read the archive \`${BATS_TEST_TMPDIR}/3.12.7.tar.gz' to checksum it"
}

@test "the generated definition is installable with python-build" {
  ldconfig -p &>/dev/null || skip "ldconfig with -p is not present"
  local archive="${BATS_TEST_TMPDIR}/3.12.7.tar.gz"
  local cache="${BATS_TEST_TMPDIR}/cache"
  local definition="${BATS_TEST_TMPDIR}/definition"
  local prefix="${BATS_TEST_TMPDIR}/install"
  pyenv-binary-generate-installer "$(create_meta)" \
    --archive-url http://example.com/3.12.7.tar.gz -o "$definition"
  mkdir -p "$cache"
  cp "$archive" "${cache}/Python-3.12.7-binary.tar.gz"
  create_stub pyenv 'echo "pyenv $*"'
  create_path_executable patchelf "exit 0"
  create_stub uname 'case "$1" in -s) echo Linux;; -m) echo x86_64;; esac'

  PYTHON_BUILD_CACHE_PATH="$cache" run \
    "${BATS_TEST_DIRNAME}/../../python-build/bin/python-build" "$definition" "$prefix"
  assert_success
  assert_line "pyenv binary relocate ${prefix}"
  assert_line "Installed Python-3.12.7-binary to ${prefix}"
  assert [ -x "${prefix}/bin/python" ]
}

@test "refuses a non-glibc Linux host for a glibc archive" {
  local out="${BATS_TEST_TMPDIR}/definition"
  pyenv-binary-generate-installer "$(create_meta Linux x86_64 'glibc 2.31')" \
    --archive-url http://example.com/a.tar.gz -o "$out"
  create_stub uname 'case "$1" in -s) echo Linux;; -m) echo x86_64;; esac'
  create_stub getconf 'exit 1'

  run bash "$out"
  assert_failure "pyenv-binary: archive needs glibc 2.31 or newer, but this system does not use glibc"
}

@test "refuses a musl Linux host when getconf is unavailable" {
  local out="${BATS_TEST_TMPDIR}/definition"
  pyenv-binary-generate-installer "$(create_meta Linux x86_64 'glibc 2.31')" \
    --archive-url http://example.com/a.tar.gz -o "$out"
  create_stub uname 'case "$1" in -s) echo Linux;; -m) echo x86_64;; esac'
  create_stub ldd 'echo "musl libc (x86_64)" >&2; exit 1'

  PATH="$(path_without getconf)" run bash "$out"
  assert_failure "pyenv-binary: archive needs glibc 2.31 or newer, but this system does not use glibc"
}

@test "refuses a uClibc Linux host when getconf is unavailable" {
  local out="${BATS_TEST_TMPDIR}/definition"
  pyenv-binary-generate-installer "$(create_meta Linux x86_64 'glibc 2.31')" \
    --archive-url http://example.com/a.tar.gz -o "$out"
  create_stub uname 'case "$1" in -s) echo Linux;; -m) echo x86_64;; esac'
  create_stub ldd 'echo "uClibc-ng 1.0.43"'

  PATH="$(path_without getconf)" run bash "$out"
  assert_failure "pyenv-binary: archive needs glibc 2.31 or newer, but this system does not use glibc"
}

@test "checks glibc version via ldd when getconf is unavailable" {
  local out="${BATS_TEST_TMPDIR}/definition"
  pyenv-binary-generate-installer "$(create_meta Linux x86_64 'glibc 2.31')" \
    --archive-url http://example.com/a.tar.gz -o "$out"
  create_stub uname 'case "$1" in -s) echo Linux;; -m) echo x86_64;; esac'

  local limited_path
  limited_path="$(path_without getconf patchelf)"

  create_stub ldd 'echo "ldd (Debian GLIBC 2.28-10) 2.28"'
  PATH="$limited_path" run bash "$out"
  assert_failure "pyenv-binary: archive needs glibc 2.31 or newer, but this system has 2.28"

  create_stub ldd 'echo "ldd (GNU libc) 2.39"'
  PATH="$limited_path" run bash "$out"
  assert_failure "pyenv-binary: need patchelf to relocate the binary"
}

@test "fails closed when neither getconf nor ldd is available" {
  local out="${BATS_TEST_TMPDIR}/definition"
  pyenv-binary-generate-installer "$(create_meta Linux x86_64 'glibc 2.31')" \
    --archive-url http://example.com/a.tar.gz -o "$out"
  create_stub uname 'case "$1" in -s) echo Linux;; -m) echo x86_64;; esac'

  PATH="$(path_without getconf ldd)" run bash "$out"
  assert_failure "pyenv-binary: archive needs glibc 2.31 or newer, but cannot determine system libc version"
}

@test "compares multi-digit glibc versions numerically" {
  local out_older="${BATS_TEST_TMPDIR}/def_older"
  local out_newer="${BATS_TEST_TMPDIR}/def_newer"
  pyenv-binary-generate-installer "$(create_meta Linux x86_64 'glibc 2.31')" \
    --archive-url http://example.com/a.tar.gz -o "$out_older"
  pyenv-binary-generate-installer "$(create_meta Linux x86_64 'glibc 2.9')" \
    --archive-url http://example.com/a.tar.gz -o "$out_newer"
  create_stub uname 'case "$1" in -s) echo Linux;; -m) echo x86_64;; esac'

  create_stub getconf 'echo "glibc 2.9"'
  run bash "$out_older"
  assert_failure "pyenv-binary: archive needs glibc 2.31 or newer, but this system has 2.9"

  create_stub getconf 'echo "glibc 2.31"'
  PATH="$(path_without patchelf)" run bash "$out_newer"
  assert_failure "pyenv-binary: need patchelf to relocate the binary"
}

@test "checks non-system library paths on macOS and skips dyld shared cache paths" {
  local out="${BATS_TEST_TMPDIR}/definition"
  local meta="$(create_meta Darwin arm64 '' /build/3.12.7)"
  local present="${BATS_TEST_TMPDIR}/libpresent.dylib"
  local missing="${BATS_TEST_TMPDIR}/libmissing.dylib"
  touch "$present"
  {
    echo "dep=/usr/lib/libSystem.B.dylib"
    echo "dep=/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation"
    echo "dep=${present}"
    echo "dep=${missing}"
  } >> "$meta"
  pyenv-binary-generate-installer "$meta" \
    --archive-url http://example.com/a.tar.gz -o "$out"
  create_stub uname 'case "$1" in -s) echo Darwin;; -m) echo arm64;; esac'

  run bash "$out"
  assert_failure "pyenv-binary: missing required system libraries: ${missing}"
}

@test "does not warn about ldconfig on macOS when required libraries exist" {
  local out="${BATS_TEST_TMPDIR}/definition"
  local meta="$(create_meta Darwin arm64 '' /build/3.12.7)"
  local present="${BATS_TEST_TMPDIR}/libpresent.dylib"
  touch "$present"
  {
    echo "dep=/usr/lib/libSystem.B.dylib"
    echo "dep=${present}"
  } >> "$meta"
  pyenv-binary-generate-installer "$meta" \
    --archive-url http://example.com/a.tar.gz -o "$out"
  create_stub uname 'case "$1" in -s) echo Darwin;; -m) echo arm64;; esac'
  create_path_executable install_name_tool true

  PATH="$(path_without otool)" run bash "$out"
  assert_failure "pyenv-binary: need otool to relocate the binary"
}
