#!/usr/bin/env bats

load test_helper

@test "outputs path to executable" {
  create_alt_executable_in_version "2.7" "python"
  create_alt_executable_in_version "3.4" "py.test"

  PYENV_VERSION=2.7 run pyenv-which python
  assert_success "${PYENV_ROOT}/versions/2.7/bin/python"

  PYENV_VERSION=3.4 run pyenv-which py.test
  assert_success "${PYENV_ROOT}/versions/3.4/bin/py.test"

  PYENV_VERSION=3.4:2.7 run pyenv-which py.test
  assert_success "${PYENV_ROOT}/versions/3.4/bin/py.test"
}

@test "skips a directory and finds an executable in the next version" {
  mkdir -p "${PYENV_ROOT}/versions/3.11/bin/demo"
  create_alt_executable_in_version "3.12" "demo"

  PYENV_VERSION=3.11:3.12 run pyenv-which demo
  assert_success "${PYENV_ROOT}/versions/3.12/bin/demo"
}

@test "rejects a directory returned by a which hook" {
  bats_require_minimum_version 1.5.0
  create_hook which directory.bash <<'SH'
PYENV_COMMAND_PATH="$PYENV_ROOT"
SH

  PYENV_VERSION=system run -127 pyenv-which demo
  assert_failure "pyenv: demo: command not found"
}

@test "searches PATH for system version" {
  create_path_executable "kill-all-humans"
  create_executable "${PYENV_ROOT}/shims" "kill-all-humans"

  PYENV_VERSION=system run pyenv-which kill-all-humans
  assert_success "${PYENV_TEST_DIR}/bin/kill-all-humans"
}

@test "--nosystem skips the implicit system fallback" {
  bats_require_minimum_version 1.5.0
  create_path_executable "demo"
  create_alt_executable_in_version "3.4.2" "other"

  PYENV_VERSION=3.4 run pyenv-which demo
  assert_success "${PYENV_TEST_DIR}/bin/demo"

  PYENV_VERSION=3.4 run -127 pyenv-which demo --nosystem
  assert_failure "pyenv: demo: command not found"
}

@test "--nosystem keeps system in the selected search order" {
  create_path_executable "demo"
  create_alt_executable_in_version "3.4.2" "demo"

  PYENV_VERSION=system:3.4 run pyenv-which demo --nosystem
  assert_success "${PYENV_TEST_DIR}/bin/demo"

  PYENV_VERSION=3.4:system run pyenv-which demo --nosystem
  assert_success "${PYENV_ROOT}/versions/3.4.2/bin/demo"
}

@test "--nosystem reports only the missing version" {
  bats_require_minimum_version 1.5.0
  create_path_executable "demo"

  PYENV_VERSION=3.4 run -127 pyenv-which demo --nosystem --skip-advice
  assert_failure <<OUT
pyenv: version \`3.4' is not installed (set by PYENV_VERSION environment variable)
pyenv: demo: command not found
OUT
}

@test "--nosystem preserves the last managed prefix for which hooks" {
  create_alt_executable_in_version "3.4.2" "other"
  create_hook which prefix.bash <<'SH'
echo "$version"
exit
SH

  PYENV_VERSION=3.4 run pyenv-which demo --nosystem
  assert_success "3.4.2"
}

@test "searches PATH for system version (shims prepended)" {
  create_path_executable "kill-all-humans"
  create_executable "${PYENV_ROOT}/shims" "kill-all-humans"

  PATH="${PYENV_ROOT}/shims:$PATH" PYENV_VERSION=system run pyenv-which kill-all-humans
  assert_success "${PYENV_TEST_DIR}/bin/kill-all-humans"
}

@test "searches PATH for system version (shims appended)" {
  create_path_executable "kill-all-humans"
  create_executable "${PYENV_ROOT}/shims" "kill-all-humans"

  PATH="$PATH:${PYENV_ROOT}/shims" PYENV_VERSION=system run pyenv-which kill-all-humans
  assert_success "${PYENV_TEST_DIR}/bin/kill-all-humans"
}

@test "searches PATH for system version (shims spread)" {
  create_path_executable "kill-all-humans"
  create_executable "${PYENV_ROOT}/shims" "kill-all-humans"

  PATH="${PYENV_ROOT}/shims:${PYENV_ROOT}/shims:/tmp/non-existent:$PATH:${PYENV_ROOT}/shims" \
    PYENV_VERSION=system run pyenv-which kill-all-humans
  assert_success "${PYENV_TEST_DIR}/bin/kill-all-humans"
}

@test "doesn't include current directory in PATH search" {
  bats_require_minimum_version 1.5.0
  create_executable "$PYENV_TEST_DIR" kill-all-humans
  cd "$PYENV_TEST_DIR"
  PATH="$(path_without "kill-all-humans")" PYENV_VERSION=system run -127 pyenv-which kill-all-humans
  assert_failure "pyenv: kill-all-humans: command not found"
}

@test "version not installed" {
  bats_require_minimum_version 1.5.0
  create_alt_executable_in_version "3.4" "py.test"
  PYENV_VERSION=3.3 run -127 pyenv-which py.test
  assert_failure <<OUT
pyenv: version \`3.3' is not installed (set by PYENV_VERSION environment variable)
pyenv: py.test: command not found

The \`py.test' command exists in these Python versions:
  3.4

Note: See 'pyenv help global' for tips on allowing multiple
      Python versions to be found at the same time.
OUT
}

@test "versions not installed" {
  bats_require_minimum_version 1.5.0
  create_alt_executable_in_version "3.4" "py.test"
  PYENV_VERSION=2.7:3.3 run -127 pyenv-which py.test
  assert_failure <<OUT
pyenv: version \`2.7' is not installed (set by PYENV_VERSION environment variable)
pyenv: version \`3.3' is not installed (set by PYENV_VERSION environment variable)
pyenv: py.test: command not found

The \`py.test' command exists in these Python versions:
  3.4

Note: See 'pyenv help global' for tips on allowing multiple
      Python versions to be found at the same time.
OUT
}

@test "version with glob characters is handled correctly" {
  bats_require_minimum_version 1.5.0
  cd "$BATS_TEST_TMPDIR"; touch 1.1
  PATH="$(path_without foo)" PYENV_VERSION="[1-9].?*" run -127 pyenv-which foo
  assert_failure
  assert_output <<!
pyenv: version \`[1-9].?*' is not installed (set by PYENV_VERSION environment variable)
pyenv: foo: command not found
!
}

@test "no executable found" {
  bats_require_minimum_version 1.5.0
  create_alt_executable_in_version "2.7" "py.test"
  PYENV_VERSION=2.7 run -127 pyenv-which fab
  assert_failure "pyenv: fab: command not found"
}

@test "no executable found for system version" {
  bats_require_minimum_version 1.5.0
  PATH="$(path_without "rake")" PYENV_VERSION=system run -127 pyenv-which rake
  assert_failure "pyenv: rake: command not found"
}

@test "executable found in other versions" {
  bats_require_minimum_version 1.5.0
  create_alt_executable_in_version "2.7" "python"
  create_alt_executable_in_version "3.3" "py.test"
  create_alt_executable_in_version "3.4" "py.test"

  PYENV_VERSION=2.7 run -127 pyenv-which py.test
  assert_failure
  assert_output <<OUT
pyenv: py.test: command not found

The \`py.test' command exists in these Python versions:
  3.3
  3.4

Note: See 'pyenv help global' for tips on allowing multiple
      Python versions to be found at the same time.
OUT
}

@test "carries original IFS within hooks" {
  create_hook which hello.bash <<SH
hellos=(\$(printf "hello\\tugly world\\nagain"))
echo HELLO="\$(printf ":%s" "\${hellos[@]}")"
exit
SH

  IFS=$' \t\n' PYENV_VERSION=system run pyenv-which anything
  assert_success
  assert_output "HELLO=:hello:ugly:world:again"
}

@test "discovers version from pyenv-version-name" {
  mkdir -p "$PYENV_ROOT"
  cat > "${PYENV_ROOT}/version" <<<"3.4"
  create_alt_executable_in_version "3.4" "python"

  mkdir -p "$PYENV_TEST_DIR"
  cd "$PYENV_TEST_DIR"

  PYENV_VERSION= run pyenv-which python
  assert_success "${PYENV_ROOT}/versions/3.4/bin/python"
}

@test "tolerates nonexistent versions from pyenv-version-name" {
  mkdir -p "$PYENV_ROOT"
  cat > "${PYENV_ROOT}/version" <<EOF
2.7
3.4
EOF
  create_alt_executable_in_version "3.4" "python"

  mkdir -p "$PYENV_TEST_DIR"
  cd "$PYENV_TEST_DIR"

  PYENV_VERSION= run pyenv-which python
  assert_success "${PYENV_ROOT}/versions/3.4/bin/python"
}

@test "resolves pyenv-latest prefixes" {
  create_alt_executable_in_version "3.4.2" "python"

  PYENV_VERSION=3.4 run pyenv-which python
  assert_success "${PYENV_ROOT}/versions/3.4.2/bin/python"
}

@test "uses _PYENV_CACHED_VERSION_NAME instead of computing the version name" {
  create_alt_executable_in_version "3.4" "python"
  create_alt_executable_in_version "3.5" "python"
  create_stub pyenv-version-name "exit 1"

  _PYENV_CACHED_VERSION_NAME=3.4 run pyenv-which python
  assert_success "${PYENV_ROOT}/versions/3.4/bin/python"

  PYENV_VERSION=3.5 _PYENV_CACHED_VERSION_NAME=3.4 run pyenv-which python
  assert_success "${PYENV_ROOT}/versions/3.5/bin/python"
}

@test "hooks get resolved version name" {
  create_hook which echo.bash <<!
echo version=\$version
exit
!

  create_alt_executable_in_version "3.4.2" "python"

  PYENV_VERSION=3.4 run pyenv-which python
  assert_success "version=3.4.2"
}

@test "skip advice suppresses error messages" {
  bats_require_minimum_version 1.5.0
  create_alt_executable_in_version "2.7" "python"
  create_alt_executable_in_version "3.3" "py.test"
  create_alt_executable_in_version "3.4" "py.test"

  PYENV_VERSION=2.7 run -127 pyenv-which py.test --skip-advice
  assert_failure
  assert_output <<OUT
pyenv: py.test: command not found
OUT
}

@test "excludes paths in _PYENV_SHIM_PATHS_{PROGRAM} from search only for PROGRAM" {
  progname='123;wacky-prog.name ^%$#'
  envvarname="_PYENV_SHIM_PATHS_123_WACKY_PROG_NAME_____"
  create_path_executable "$progname"

  for dir_ in "$BATS_TEST_TMPDIR/alt-path"{1,2}; do
    mkdir -p "$dir_"
    ln -s "${PYENV_TEST_DIR}/bin/$progname" "$dir_/$progname"
    eval 'export '"$envvarname"'="$dir_${'"$envvarname"':+:$'"$envvarname"'}"'
    PATH="$dir_:$PATH"
  done
  create_executable "$dir_" "normal_program"

  run pyenv-which "$progname"
  assert_success
  assert_output <<!
$PYENV_TEST_DIR/bin/$progname
!

  run pyenv-which "normal_program"
  assert_success
  assert_output <<!
$dir_/normal_program
!
}
