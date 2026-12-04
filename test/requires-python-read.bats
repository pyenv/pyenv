#!/usr/bin/env bats

load test_helper

_setup() {
  mkdir -p "${PYENV_TEST_DIR}/myproject"
  cd "${PYENV_TEST_DIR}/myproject"
}

@test "fails without arguments" {
  run pyenv-requires-python-read
  assert_failure
}

@test "succeeds with no output for a missing file" {
  run pyenv-requires-python-read non-existent
  assert_success ""
}

@test "reads a double-quoted value" {
  cat > pyproject.toml <<!
[project]
name = "example"
requires-python = ">=3.9"
!
  run pyenv-requires-python-read pyproject.toml
  assert_success ">=3.9"
}

@test "reads a single-quoted value with commas and spaces" {
  cat > pyproject.toml <<!
[project]
requires-python = '>=3.9, <3.13'
!
  run pyenv-requires-python-read pyproject.toml
  assert_success ">=3.9, <3.13"
}

@test "succeeds with no output if the key is missing" {
  cat > pyproject.toml <<!
[project]
name = "example"
!
  run pyenv-requires-python-read pyproject.toml
  assert_success ""
}

@test "ignores the key outside the project table" {
  cat > pyproject.toml <<!
requires-python = ">=3.8"

[project]
name = "example"

[tool.example]
requires-python = ">=3.10"
!
  run pyenv-requires-python-read pyproject.toml
  assert_success ""
}

@test "ignores array tables that follow the project table" {
  cat > pyproject.toml <<!
[project]
name = "example"

[[tool.example.item]]
requires-python = ">=3.10"
!
  run pyenv-requires-python-read pyproject.toml
  assert_success ""
}

@test "allows comments, spaces and CRLF line endings" {
  printf '%s\r\n' '[ project ]  # metadata' 'name = "example"' '  requires-python  =  ">=3.10"  # comment' > pyproject.toml
  run pyenv-requires-python-read pyproject.toml
  assert_success ">=3.10"
}

@test "reads from a quoted project table name" {
  cat > pyproject.toml <<!
["project"]
requires-python = ">=3.10"
!
  run pyenv-requires-python-read pyproject.toml
  assert_success ">=3.10"
}

@test "skips a UTF-8 byte order mark" {
  printf '\xef\xbb\xbf%s\n%s\n' '[project]' 'requires-python = ">=3.12"' > pyproject.toml
  run pyenv-requires-python-read pyproject.toml
  assert_success ">=3.12"
}

@test "reads the key from a file without a trailing newline" {
  printf '%s\n%s' '[project]' 'requires-python = ">=3.11"' > pyproject.toml
  run pyenv-requires-python-read pyproject.toml
  assert_success ">=3.11"
}
