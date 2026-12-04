#!/usr/bin/env bats

load test_helper

_setup() {
  mkdir -p "${PYENV_TEST_DIR}/myproject"
  cd "${PYENV_TEST_DIR}/myproject"
}

write_pyproject() {
  cat > pyproject.toml <<!
[project]
name = "example"
requires-python = "$1"
!
}

stub_installed() {
  create_stub pyenv-versions "printf '%s\n' $*"
}

@test "fails without pyproject.toml" {
  run pyenv-requires-python
  assert_failure
  assert_output <<!
pyenv: no \`pyproject.toml' found in the current directory or its parents
!
}

@test "fails without requires-python" {
  cat > pyproject.toml <<!
[project]
name = "example"
!
  run pyenv-requires-python
  assert_failure
  assert_output <<!
pyenv: no \`requires-python' found in \`${PYENV_TEST_DIR}/myproject/pyproject.toml'
!
}

@test "lists matching installed versions, newest last" {
  write_pyproject ">=3.9,<3.13"
  stub_installed 3.13.1 3.8.20 3.12.4 3.9.21 3.10.0 3.12.4t pypy3.10-7.3.17 3.12-dev
  run pyenv-requires-python
  assert_success
  assert_output <<!
3.9.21
3.10.0
3.12.4
!
}

@test "lists matching known versions" {
  write_pyproject ">=3.12"
  create_stub pyenv-install "printf '%s\n' 3.11.9 3.12.0 3.12.1 3.13.0"
  run pyenv-requires-python --known
  assert_success
  assert_output <<!
3.12.0
3.12.1
3.13.0
!
}

@test "uses the nearest pyproject.toml in a parent directory" {
  write_pyproject "==3.10.*"
  mkdir -p sub/dir
  cat > sub/pyproject.toml <<!
[project]
name = "nested"
requires-python = "==3.11.*"
!
  cd sub/dir
  stub_installed 3.10.4 3.11.2 3.12.1
  run pyenv-requires-python
  assert_success "3.11.2"
}

@test "supports the compatible release operator" {
  write_pyproject "~=3.11.2"
  stub_installed 3.11.1 3.11.2 3.11.9 3.12.0
  run pyenv-requires-python
  assert_success
  assert_output <<!
3.11.2
3.11.9
!
}

@test "supports wildcards with == and !=" {
  write_pyproject ">=3.10, !=3.11.*, ==3.*"
  stub_installed 3.10.4 3.11.2 3.12.1 4.0.0
  run pyenv-requires-python
  assert_success
  assert_output <<!
3.10.4
3.12.1
!
}

@test "skips versions with more than three release segments" {
  write_pyproject ">=3.12"
  stub_installed 3.12.1 3.12.1.1
  run pyenv-requires-python
  assert_success "3.12.1"
}

@test "pads missing release segments with zeros" {
  write_pyproject "==3.12"
  stub_installed 3.12.0 3.12.1
  run pyenv-requires-python
  assert_success "3.12.0"
}

@test "skips prereleases unless the specifier names one" {
  write_pyproject ">=3.13"
  stub_installed 3.13.0rc2 3.13.0 3.14.0a1
  run pyenv-requires-python
  assert_success "3.13.0"
}

@test "includes and orders prereleases if the specifier names one" {
  write_pyproject ">=3.13.0rc1"
  stub_installed 3.14.0a1 3.13.0 3.13.0rc2 3.13.0rc1
  run pyenv-requires-python
  assert_success
  assert_output <<!
3.13.0rc1
3.13.0rc2
3.13.0
3.14.0a1
!
}

@test "excluding a prerelease doesn't include other prereleases" {
  write_pyproject ">=3.13, !=3.14.0a1"
  stub_installed 3.13.1 3.14.0a2
  run pyenv-requires-python
  assert_success "3.13.1"
}

@test "an exclusive upper bound excludes its own prereleases" {
  write_pyproject ">=3.13.0rc1,<3.14"
  stub_installed 3.13.1 3.14.0a1
  run pyenv-requires-python
  assert_success "3.13.1"
}

@test "fails for an unsupported specifier" {
  write_pyproject "===3.12.1"
  stub_installed 3.12.1
  run pyenv-requires-python
  assert_failure
  assert_output <<!
pyenv: unsupported \`requires-python' specifier \`===3.12.1' in \`${PYENV_TEST_DIR}/myproject/pyproject.toml'
!
}

@test "fails for the compatible release operator with a single segment" {
  write_pyproject "~=3"
  stub_installed 3.12.1
  run pyenv-requires-python
  assert_failure
  assert_output <<!
pyenv: unsupported \`requires-python' specifier \`~=3' in \`${PYENV_TEST_DIR}/myproject/pyproject.toml'
!
}

@test "fails if no installed versions match" {
  write_pyproject ">=3.14"
  stub_installed 3.12.1 3.13.0
  run pyenv-requires-python
  assert_failure
  assert_output <<!
pyenv: no installed versions satisfy \`>=3.14' from \`${PYENV_TEST_DIR}/myproject/pyproject.toml'
!
}

@test "fails if no versions are installed" {
  write_pyproject ">=3.9"
  create_stub pyenv-versions "true"
  run pyenv-requires-python
  assert_failure
  assert_output <<!
pyenv: no installed versions satisfy \`>=3.9' from \`${PYENV_TEST_DIR}/myproject/pyproject.toml'
!
}

@test "completes --known" {
  run pyenv-completions requires-python
  assert_success
  assert_output <<!
--help
--known
!
}

@test "fails for an unknown option" {
  run pyenv-requires-python --foo
  assert_failure
}
