#!/usr/bin/env bats

load test_helper

create_version() {
  mkdir -p "${PYENV_ROOT}/versions/$1"
}

create_alias() {
  mkdir -p "${PYENV_ROOT}/versions"
  ln -s "$2" "${PYENV_ROOT}/versions/$1"
}

create_external_version() {
  mkdir -p "$PYENV_TEST_DIR/${1:?}"
  create_alias "${1:?}" "$PYENV_TEST_DIR/${1:?}"
}

_setup() {
  mkdir -p "$PYENV_TEST_DIR"
  cd "$PYENV_TEST_DIR"
}

stub_system_python() {
  local stub="${PYENV_TEST_DIR}/bin/python"
  mkdir -p "$(dirname "$stub")"
  touch "$stub" && chmod +x "$stub"
}

@test "no versions installed" {
  stub_system_python
  assert [ ! -d "${PYENV_ROOT}/versions" ]
  run pyenv-versions
  assert_success "* system (set by ${PYENV_ROOT}/version)"
}

@test "not even system python available" {
  PATH="$(path_without python python2 python3)" run pyenv-versions
  assert_failure
  assert_output "Warning: no Python detected on the system"
}

@test "bare output no versions installed" {
  assert [ ! -d "${PYENV_ROOT}/versions" ]
  run pyenv-versions --bare
  assert_success ""
}

@test "single version installed" {
  stub_system_python
  create_version "3.3"
  run pyenv-versions
  assert_success
  assert_output <<OUT
* system (set by ${PYENV_ROOT}/version)
  3.3
OUT
}

@test "single version bare" {
  create_version "3.3"
  run pyenv-versions --bare
  assert_success "3.3"
}

@test "version with glob characters is handled correctly" {
  stub_system_python
  create_version "[1-9].?*"
  cd "$BATS_TEST_TMPDIR"; touch 1.1
  run pyenv-versions
  assert_success
  assert_output <<OUT
* system (set by ${PYENV_ROOT}/version)
  [1-9].?*
OUT
}

@test "multiple versions and envs" {
  stub_system_python
  create_version "2.7.6"
  create_version "3.4.0"
  create_version "3.4.0/envs/foo"
  create_version "3.4.0/envs/bar"
  create_version "3.5.2"
  run pyenv-versions
  assert_success <<OUT
* system (set by ${PYENV_ROOT}/version)
  2.7.6
  3.4.0
  3.4.0/envs/bar
  3.4.0/envs/foo
  3.5.2
OUT
}

@test "envs in a symlinked versions directory" {
  stub_system_python
  mkdir -p "${PYENV_TEST_DIR}/versions/3.4.0/envs/foo" "$PYENV_ROOT"
  ln -s "${PYENV_TEST_DIR}/versions" "${PYENV_ROOT}/versions"
  PYENV_VERSION=3.4.0/envs/foo run pyenv-versions
  assert_success <<OUT
  system
  3.4.0
* 3.4.0/envs/foo (set by PYENV_VERSION environment variable)
OUT

  ln -s 3.4.0 "${PYENV_TEST_DIR}/versions/3.4"
  run pyenv-versions --bare --skip-aliases
  assert_success <<OUT
3.4.0
3.4.0/envs/foo
OUT
}

@test "skips envs with --skip-envs" {
  stub_system_python
  create_version "3.3.3"
  create_version "3.4.0"
  create_version "3.4.0/envs/foo"
  create_version "3.4.0/envs/bar"
  create_version "3.5.0"

  run pyenv-versions --skip-envs
  assert_success <<OUT
* system (set by ${PYENV_ROOT}/version)
  3.3.3
  3.4.0
  3.5.0
OUT
}

@test "indicates current version" {
  stub_system_python
  create_version "3.3.3"
  create_version "3.4.0"
  PYENV_VERSION=3.3.3 run pyenv-versions
  assert_success
  assert_output <<OUT
  system
* 3.3.3 (set by PYENV_VERSION environment variable)
  3.4.0
OUT
}

@test "bare doesn't indicate current version" {
  create_version "3.3.3"
  create_version "3.4.0"
  PYENV_VERSION=3.3.3 run pyenv-versions --bare
  assert_success
  assert_output <<OUT
3.3.3
3.4.0
OUT
}

@test "globally selected version" {
  stub_system_python
  create_version "3.3.3"
  create_version "3.4.0"
  cat > "${PYENV_ROOT}/version" <<<"3.3.3"
  run pyenv-versions
  assert_success
  assert_output <<OUT
  system
* 3.3.3 (set by ${PYENV_ROOT}/version)
  3.4.0
OUT
}

@test "per-project version" {
  stub_system_python
  create_version "3.3.3"
  create_version "3.4.0"
  cat > ".python-version" <<<"3.3.3"
  run pyenv-versions
  assert_success
  assert_output <<OUT
  system
* 3.3.3 (set by ${PYENV_TEST_DIR}/.python-version)
  3.4.0
OUT
}

@test "ignores non-directories under versions" {
  create_version "3.3"
  touch "${PYENV_ROOT}/versions/hello"

  run pyenv-versions --bare
  assert_success "3.3"
}

@test "lists symlinks under versions" {
  create_version "2.7.8"
  create_alias "2.7" "2.7.8"

  run pyenv-versions --bare
  assert_success
  assert_output <<OUT
2.7
2.7.8
OUT
}

@test "doesn't list symlink aliases when --skip-aliases" {
  create_version "1.8.7"
  create_alias "1.8" "1.8.7"
  create_external_version "moo"

  run pyenv-versions --bare --skip-aliases
  assert_success <<OUT
1.8.7
moo
OUT
}

@test "--executables lists executables everywhere and overrides other switches" {
  create_alt_executable_in_version "3.5.0" "python"
  create_alt_executable_in_version "3.5.0" "python1"
  create_alt_executable_in_version "3.6.0" "python"
  create_alt_executable_in_version "3.5.0/envs/foo" "python_foo"
  create_alt_executable_in_version "3.6.0/envs/bar" "python_bar"
  create_alias "bar" "3.6.0/envs/bar"
  create_external_version "moo"
  create_alt_executable_in_version "moo" "moopython"

  run pyenv-versions --skip-aliases --skip-envs --executables
  assert_success "moopython/python/python1/python_bar/python_foo/"
}

@test "--executables ignores CDPATH and leaves sort in the caller's directory" {
  create_alt_executable_in_version "3.12" python
  create_executable "$PWD/decoy/root/versions/3.12/bin" unexpected
  export REAL_SORT="$(type -P sort)"
  create_stub sort 'exit 1'
  create_executable "$PWD/tools" sort <<'SH'
[ "$PWD" = "$PYENV_TEST_DIR" ] || exit 1
exec "$REAL_SORT" "$@"
SH
  export PATH="tools:$PATH"
  export PYENV_ROOT=root
  export CDPATH="$PWD/decoy"

  run pyenv-versions --executables
  assert_success "python/"
}

@test "--executables does not start sort without version directories" {
  mkdir -p "$PYENV_ROOT/versions"
  create_stub sort 'exit 1'

  run pyenv-versions --executables
  assert_success ""

  touch "$PYENV_ROOT/versions/.gitkeep"
  create_alias "missing" "no-such-version"
  run pyenv-versions --executables
  assert_success ""
}

@test "--executables skips a linked bin but keeps a different env with the same name" {
  create_alt_executable_in_version "3.11/envs/shared env" first
  create_alt_executable_in_version "3.12/envs/shared env" second
  create_alias "shared env" "${PYENV_ROOT}/versions/3.11/envs/shared env"

  # Keep duplicate names visible so the final sort cannot hide a second scan.
  export REAL_SORT="$(type -P sort)"
  create_stub sort <<'SH'
exec "$REAL_SORT" -z
SH

  run pyenv-versions --executables
  assert_success "first/second/"
}

@test "--known is an alias to pyenv-install --list" {
  create_version "3.3.3"
  create_stub pyenv-install 'echo "pyenv-install $*"'

  run pyenv-versions --known
  assert_success "pyenv-install --list"

  run pyenv-versions -k
  assert_success "pyenv-install --list"
}

@test "--known passes --bare through to pyenv-install --list" {
  create_stub pyenv-install 'echo "pyenv-install $*"'

  run pyenv-versions --bare -k
  assert_success "pyenv-install --list --bare"

  run pyenv-versions --known --bare
  assert_success "pyenv-install --list --bare"
}

@test "lists dot directories under versions" {
  create_version ".venv"

  run pyenv-versions --bare
  assert_success ".venv"
}

@test "sort supports version sorting" {
  create_version "1.9.0"
  create_version "1.53.0"
  create_version "1.218.0"
  create_path_executable sort <<SH
#!$BASH
cat >/dev/null
if [ "\$1" == "--version-sort" ]; then
  echo "${PYENV_ROOT}/versions/1.9.0"
  echo "${PYENV_ROOT}/versions/1.53.0"
  echo "${PYENV_ROOT}/versions/1.218.0"
else exit 1
fi
SH

  run pyenv-versions --bare
  assert_success
  assert_output <<OUT
1.9.0
1.53.0
1.218.0
OUT
}

@test "sort doesn't support version sorting" {
  create_version "1.9.0"
  create_version "1.53.0"
  create_version "1.218.0"
  create_path_executable sort <<SH
#!$BASH
exit 1
SH

  run pyenv-versions --bare
  assert_success
  assert_output <<OUT
1.218.0
1.53.0
1.9.0
OUT
}

@test "non-bare output shows symlink contents" {
  stub_system_python
  create_version "1.9.0"
  create_alias "link" "1.9.0"

  run pyenv-versions
  assert_success
  assert_output <<OUT
* system (set by ${PYENV_ROOT}/version)
  1.9.0
  link --> 1.9.0
OUT
}
