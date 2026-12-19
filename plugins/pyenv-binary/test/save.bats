#!/usr/bin/env bats

load test_helper
load binary_helper

_setup() {
  PATH="${BATS_TEST_TMPDIR}/stubs:${BATS_TEST_DIRNAME}/../../python-build/bin:$PATH"
}

create_version() {
  mkdir -p "${PYENV_ROOT}/versions/$1/bin"
}

platform() {
  echo "$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m)"
}

@test "fails with no version given" {
  run pyenv-binary-save
  assert_failure "Usage: pyenv binary save <version> [<output-dir>] [--name <name>] [--source-version <version>]"
}

@test "fails for a version that is not installed" {
  run pyenv-binary-save 9.9.9
  assert_failure "pyenv-binary: version \`9.9.9' is not installed"
}

@test "rejects a version name containing a slash" {
  run pyenv-binary-save "foo/bar"
  assert_failure "pyenv-binary: invalid version name \`foo/bar'"
}

@test "rejects the parent directory reference" {
  run pyenv-binary-save ".."
  assert_failure "pyenv-binary: invalid version name \`..'"
}

@test "packages an installed version" {
  create_version "3.12.7"
  local out="${BATS_TEST_TMPDIR}/dist"
  local archive="${out}/3.12.7-$(platform).tar.xz"

  run pyenv-binary-save "3.12.7" "$out"
  assert_success "Saved 3.12.7-$(platform).tar.xz and 3.12.7-$(platform).meta to $out"
  assert [ -f "$archive" ]
  assert [ -f "${out}/3.12.7-$(platform).meta" ]
  run tar -tJf "$archive"
  assert_success
  assert_line 0 "3.12.7/"
}

@test "uses an explicit package name" {
  create_version "3.12.7"
  local out="${BATS_TEST_TMPDIR}/dist"

  run pyenv-binary-save "3.12.7" "$out" --name "custom"
  assert_success "Saved custom.tar.xz and custom.meta to $out"
  assert [ -f "${out}/custom.tar.xz" ]
  run grep '^archive=' "${out}/custom.meta"
  assert_success "archive=custom.tar.xz"
}

@test "records the source version for a renamed build" {
  create_version "3.12.7-ubuntu-24.04-x86_64"
  local out="${BATS_TEST_TMPDIR}/dist"

  run pyenv-binary-save "3.12.7-ubuntu-24.04-x86_64" "$out" \
    --name "3.12.7-ubuntu-24.04-x86_64" --source-version "3.12.7"
  assert_success
  run grep '^source_version=' "${out}/3.12.7-ubuntu-24.04-x86_64.meta"
  assert_success "source_version=3.12.7"
}

@test "rejects an option as the source version" {
  run pyenv-binary-save "3.12.7" --source-version --name custom
  assert_failure "pyenv-binary: --source-version needs a value"
}

@test "rejects control characters in the version" {
  local version=$'3.12.7\nsource_version=other'
  create_version "$version"

  run pyenv-binary-save "$version" "$BATS_TEST_TMPDIR/dist" --source-version 3.12.7
  assert_failure "pyenv-binary: invalid version name \`$version'"
  [ ! -e "$BATS_TEST_TMPDIR/dist" ]
}

@test "rejects control characters in the source version" {
  create_version 3.12.7

  run pyenv-binary-save 3.12.7 --source-version $'3.12.7\nother'
  assert_failure "pyenv-binary: invalid source version \`3.12.7"$'\n'"other'"
}

@test "fails when --name has no value" {
  run pyenv-binary-save "3.12.7" --name
  assert_failure "pyenv-binary: --name needs a value"
}

@test "rejects an invalid package name" {
  create_version "3.12.7"

  run pyenv-binary-save "3.12.7" --name "foo/bar"
  assert_failure "pyenv-binary: invalid package name \`foo/bar'"
}

@test "records the platform in the metadata" {
  create_version "3.12.7"
  create_stub readelf true
  local out="${BATS_TEST_TMPDIR}/dist"
  pyenv-binary-save "3.12.7" "$out" >/dev/null

  run cat "${out}/3.12.7-$(platform).meta"
  assert_success
  assert_line "version=3.12.7"
  assert_line "platform=$(platform)"
  assert_line "archive=3.12.7-$(platform).tar.xz"
}

@test "records the original installation prefix" {
  create_version "3.12.7"
  local out="${BATS_TEST_TMPDIR}/dist"
  pyenv-binary-save "3.12.7" "$out" >/dev/null

  run grep '^build_prefix=' "${out}/3.12.7-$(platform).meta"
  assert_success "build_prefix=${PYENV_ROOT}/versions/3.12.7"
}

@test "records the detected distribution" {
  create_version "3.12.7"
  set_platform Darwin arm64 'macos 15.5'

  run pyenv-binary-save "3.12.7" "${BATS_TEST_TMPDIR}/dist"
  assert_success
  run grep '^distro=' "${BATS_TEST_TMPDIR}/dist/3.12.7-darwin-arm64.meta"
  assert_success "distro=macos 15.5"
}

@test "fails when readelf is not available" {
  create_version "3.12.7"
  create_stub uname 'case "$1" in -s) echo Linux;; -m) echo x86_64;; esac'

  PATH="$(path_without readelf)" run pyenv-binary-save "3.12.7" "${BATS_TEST_TMPDIR}/dist"
  assert_failure "pyenv-binary: need readelf to inspect shared libraries"
  assert [ ! -e "${BATS_TEST_TMPDIR}/dist/3.12.7-$(platform).tar.xz" ]
}

@test "skips scripts alongside the interpreter when inspecting shared libraries" {
  create_version 3.12.7
  local bin="$PYENV_ROOT/versions/3.12.7/bin"
  printf '\177ELF' > "$bin/python3.12"
  echo '#!/bin/sh' > "$bin/python-helper"
  ln -s python-helper "$bin/python3.12-config"
  set_platform Linux x86_64 'ubuntu 24.04'
  create_stub readelf '[ "$1" = --version ] || echo "$2" >> "$BATS_TEST_TMPDIR/scanned"'
  create_stub ldd true

  run pyenv-binary-save 3.12.7 "$BATS_TEST_TMPDIR/dist"
  assert_success
  assert_equal "$bin/python3.12" "$(cat "$BATS_TEST_TMPDIR/scanned")"
}

@test "records only direct libraries resolved outside the prefix" {
  create_version "3.12.7"
  touch "${PYENV_ROOT}/versions/3.12.7/bin/python3.12"
  create_path_executable uname <<'STUB'
case "$1" in
  -s) echo Linux ;;
  -m) echo x86_64 ;;
esac
STUB
  create_path_executable ldd <<'STUB'
prefix="${PYENV_ROOT}/versions/3.12.7"
cat <<EOF
	linux-vdso.so.1 (0x00007ffd1adfe000)
	libpython3.12.so.1.0 => ${prefix}/lib/libpython3.12.so.1.0 (0x00007f4a3c000000)
	libm.so.6 => /lib/x86_64-linux-gnu/libm.so.6 (0x00007f4a3bc00000)
	libc.so.6 => /lib/x86_64-linux-gnu/libc.so.6 (0x00007f4a3b800000)
	/lib64/ld-linux-x86-64.so.2 (0x00007f4a3c200000)
EOF
STUB
  create_path_executable readelf <<'STUB'
cat <<EOF
 0x0000000000000001 (NEEDED)             Shared library: [libpython3.12.so.1.0]
 0x0000000000000001 (NEEDED)             Shared library: [libm.so.6]
EOF
STUB

  run pyenv-binary-save "3.12.7" "${BATS_TEST_TMPDIR}/dist"
  assert_success
  run grep '^dep=' "${BATS_TEST_TMPDIR}/dist/"*.meta
  assert_output "dep=libm.so.6"
}

@test "records only the libraries otool resolves outside the prefix" {
  create_version "3.12.7"
  touch "${PYENV_ROOT}/versions/3.12.7/bin/python3.12"
  create_path_executable uname <<'STUB'
case "$1" in
  -s) echo Darwin ;;
  -m) echo arm64 ;;
esac
STUB
  create_stub sw_vers 'echo 15.5'
  create_path_executable otool <<'STUB'
prefix="${PYENV_ROOT}/versions/3.12.7"
cat <<EOF
${2}:
	@rpath/libpython3.12.dylib (compatibility version 3.12.0, current version 3.12.0)
	${prefix}/lib/libcrypto.3.dylib (compatibility version 3.0.0, current version 3.0.0)
	/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1345.0.0)
EOF
STUB

  run pyenv-binary-save "3.12.7" "${BATS_TEST_TMPDIR}/dist"
  assert_success
  run grep '^dep=' "${BATS_TEST_TMPDIR}/dist/"*.meta
  assert_output "dep=/usr/lib/libSystem.B.dylib"
}
