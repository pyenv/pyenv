#!/usr/bin/env bats

load test_helper

_setup() {
  mkdir -p "${PYENV_TEST_DIR}/myproject"
  cd "${PYENV_TEST_DIR}/myproject"
  # Minimal stand-in for gnprice/toml-cli: it only checks the arguments and
  # finds a one-line `requires-python = "..."'. It lives in its own directory
  # so that tests can hide it with path_without.
  create_executable "${PYENV_TEST_DIR}/toml-cli" toml <<'!'
if [[ $* == "get --help" ]]; then
  echo "    -r, --raw    Print strings raw, not as JSON"
  exit
fi
if [[ $# -ne 4 || $1 != get || $2 != --raw || $4 != project.requires-python ]]; then
  echo "toml: unexpected arguments: $*" >&2
  exit 2
fi
value="$(sed -n 's/^requires-python = "\(.*\)"$/\1/p' "$3")"
[[ -n $value ]] || exit 1
# Expand escapes such as \n, like a TOML basic string
printf '%b\n' "$value"
!
  PATH="${PYENV_TEST_DIR}/toml-cli:$PATH"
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

# Stand-in for toml-cli from PyPI, which is a different tool
stub_toml_without_raw() {
  create_executable "${PYENV_TEST_DIR}/toml-cli" toml <<'!'
if [[ $* == "get --help" ]]; then echo "--toml-path"; exit; fi
echo "No such option: --raw" >&2
exit 2
!
}

skip_without_tomllib() {
  python3 -I -c 'import tomllib' 2>/dev/null || skip "needs python3 with tomllib"
}

@test "fails without pyproject.toml" {
  run pyenv-toml-requires-python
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
  run pyenv-toml-requires-python
  assert_failure
  assert_output <<!
pyenv: no \`requires-python' found in \`${PYENV_TEST_DIR}/myproject/pyproject.toml'
!
}

@test "lists matching installed versions, newest last" {
  write_pyproject ">=3.9,<3.13"
  stub_installed 3.13.1 3.8.20 3.12.4 3.9.21 3.10.0 3.12.4t pypy3.10-7.3.17 3.12-dev
  run pyenv-toml-requires-python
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
  run pyenv-toml-requires-python --known
  assert_success
  assert_output <<!
3.12.0
3.12.1
3.13.0
!
}

@test "reads a requires-python value that spans lines" {
  write_pyproject '>=3.12,\n<3.13'
  stub_installed 3.11.9 3.12.4 3.13.0
  run pyenv-toml-requires-python
  assert_success "3.12.4"
}

@test "python3 fallback reads a requires-python value that spans lines" {
  PATH="$(path_without toml)"
  skip_without_tomllib
  write_pyproject '>=3.12,\n<3.13'
  stub_installed 3.11.9 3.12.4 3.13.0
  run pyenv-toml-requires-python
  assert_success "3.12.4"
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
  run pyenv-toml-requires-python
  assert_success "3.11.2"
}

@test "shows toml-cli errors" {
  write_pyproject ">=3.12"
  create_executable "${PYENV_TEST_DIR}/toml-cli" toml <<'!'
if [[ $* == "get --help" ]]; then echo "--raw"; exit; fi
echo "toml: invalid TOML" >&2
exit 1
!
  run pyenv-toml-requires-python
  assert_failure
  assert_output "toml: invalid TOML"
}

@test "falls back to python3 with tomllib" {
  PATH="$(path_without toml)"
  skip_without_tomllib
  cat > pyproject.toml <<!
[project]
name = "example"
requires-python = '>=3.12'  # a comment
!
  stub_installed 3.11.9 3.12.1
  run pyenv-toml-requires-python
  assert_success "3.12.1"
}

@test "falls back to python3 if toml doesn't support --raw" {
  skip_without_tomllib
  stub_toml_without_raw
  write_pyproject ">=3.12"
  stub_installed 3.11.9 3.12.1
  run pyenv-toml-requires-python
  assert_success "3.12.1"
}

@test "falls back to python3 if toml is a shim of a version that isn't selected" {
  skip_without_tomllib
  create_executable "${PYENV_TEST_DIR}/toml-cli" toml <<'!'
echo "pyenv: toml: command not found" >&2
exit 127
!
  write_pyproject ">=3.12"
  stub_installed 3.11.9 3.12.1
  run pyenv-toml-requires-python
  assert_success "3.12.1"
}

@test "python3 fallback fails without requires-python" {
  PATH="$(path_without toml)"
  skip_without_tomllib
  cat > pyproject.toml <<!
[tool.example]
requires-python = ">=3.12"
!
  run pyenv-toml-requires-python
  assert_failure
  assert_output <<!
pyenv: no \`requires-python' found in \`${PYENV_TEST_DIR}/myproject/pyproject.toml'
!
}

@test "python3 fallback fails for invalid TOML" {
  PATH="$(path_without toml)"
  skip_without_tomllib
  echo "[project" > pyproject.toml
  run pyenv-toml-requires-python
  assert_failure
  assert_output_glob "pyenv: cannot read \`${PYENV_TEST_DIR}/myproject/pyproject.toml': *"
}

@test "python3 fallback fails for a file that isn't UTF-8" {
  PATH="$(path_without toml)"
  skip_without_tomllib
  printf '\xff\n' > pyproject.toml
  run pyenv-toml-requires-python
  assert_failure
  assert_output_glob "pyenv: cannot read \`${PYENV_TEST_DIR}/myproject/pyproject.toml': *"
}

@test "fails without toml-cli or python3 with tomllib" {
  PATH="$(path_without toml)"
  write_pyproject ">=3.12"
  create_stub python3 "exit 1"
  run pyenv-toml-requires-python
  assert_failure
  assert_output <<!
pyenv: reading \`pyproject.toml' needs \`toml' (https://github.com/gnprice/toml-cli) or a \`python3' with \`tomllib' (3.11+)
!
}

@test "fails if toml doesn't support --raw and python3 has no tomllib" {
  stub_toml_without_raw
  write_pyproject ">=3.12"
  create_stub python3 "exit 1"
  run pyenv-toml-requires-python
  assert_failure
  assert_output <<!
pyenv: reading \`pyproject.toml' needs \`toml' (https://github.com/gnprice/toml-cli) or a \`python3' with \`tomllib' (3.11+)
!
}

@test "supports the compatible release operator" {
  write_pyproject "~=3.11.2"
  stub_installed 3.11.1 3.11.2 3.11.9 3.12.0
  run pyenv-toml-requires-python
  assert_success
  assert_output <<!
3.11.2
3.11.9
!
}

@test "supports wildcards with == and !=" {
  write_pyproject ">=3.10, !=3.11.*, ==3.*"
  stub_installed 3.10.4 3.11.2 3.12.1 4.0.0
  run pyenv-toml-requires-python
  assert_success
  assert_output <<!
3.10.4
3.12.1
!
}

@test "skips versions with more than three release segments" {
  write_pyproject ">=3.12"
  stub_installed 3.12.1 3.12.1.1
  run pyenv-toml-requires-python
  assert_success "3.12.1"
}

@test "pads missing release segments with zeros" {
  write_pyproject "==3.12"
  stub_installed 3.12.0 3.12.1
  run pyenv-toml-requires-python
  assert_success "3.12.0"
}

@test "skips prereleases unless the specifier names one" {
  write_pyproject ">=3.13"
  stub_installed 3.13.0rc2 3.13.0 3.14.0a1
  run pyenv-toml-requires-python
  assert_success "3.13.0"
}

@test "includes and orders prereleases if the specifier names one" {
  write_pyproject ">=3.13.0rc1"
  stub_installed 3.14.0a1 3.13.0 3.13.0rc2 3.13.0rc1
  run pyenv-toml-requires-python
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
  run pyenv-toml-requires-python
  assert_success "3.13.1"
}

@test "an exclusive upper bound excludes its own prereleases" {
  write_pyproject ">=3.13.0rc1,<3.14"
  stub_installed 3.13.1 3.14.0a1
  run pyenv-toml-requires-python
  assert_success "3.13.1"
}

@test "fails for an unsupported specifier" {
  write_pyproject "===3.12.1"
  stub_installed 3.12.1
  run pyenv-toml-requires-python
  assert_failure
  assert_output <<!
pyenv: unsupported \`requires-python' specifier \`===3.12.1' in \`${PYENV_TEST_DIR}/myproject/pyproject.toml'
!
}

@test "fails for the compatible release operator with a single segment" {
  write_pyproject "~=3"
  stub_installed 3.12.1
  run pyenv-toml-requires-python
  assert_failure
  assert_output <<!
pyenv: unsupported \`requires-python' specifier \`~=3' in \`${PYENV_TEST_DIR}/myproject/pyproject.toml'
!
}

@test "fails if no installed versions match" {
  write_pyproject ">=3.14"
  stub_installed 3.12.1 3.13.0
  run pyenv-toml-requires-python
  assert_failure
  assert_output <<!
pyenv: no installed versions satisfy \`>=3.14' from \`${PYENV_TEST_DIR}/myproject/pyproject.toml'
!
}

@test "fails if no versions are installed" {
  write_pyproject ">=3.9"
  create_stub pyenv-versions "true"
  run pyenv-toml-requires-python
  assert_failure
  assert_output <<!
pyenv: no installed versions satisfy \`>=3.9' from \`${PYENV_TEST_DIR}/myproject/pyproject.toml'
!
}

@test "completes --known" {
  run pyenv-completions toml-requires-python
  assert_success
  assert_output <<!
--help
--known
!
}

@test "fails for an unknown option" {
  run pyenv-toml-requires-python --foo
  assert_failure
}
