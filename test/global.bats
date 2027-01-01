#!/usr/bin/env bats

load test_helper

@test "default" {
  run pyenv-global
  assert_success
  assert_output "system"
}

@test "does not start the reader when all global files are missing or empty" {
  mkdir -p "$PYENV_ROOT"
  touch "$PYENV_ROOT/version"
  create_stub pyenv-version-file-read 'echo "unexpected reader invocation" >&2'

  run pyenv-global
  assert_success "system"
}

@test "checks legacy files in order when the current file has no versions" {
  mkdir -p "$PYENV_ROOT"
  echo "# comment only" > "$PYENV_ROOT/version"
  printf '%s\n' 3.12.0 3.11.0 > "$PYENV_ROOT/global"
  echo 3.10.0 > "$PYENV_ROOT/default"

  run pyenv-global
  assert_success $'3.12.0\n3.11.0'

  : > "$PYENV_ROOT/global"
  run pyenv-global
  assert_success "3.10.0"
}

@test "read PYENV_ROOT/version" {
  mkdir -p "$PYENV_ROOT"
  echo "1.2.3" > "$PYENV_ROOT/version"
  run pyenv-global
  assert_success
  assert_output "1.2.3"
}

@test "version with glob characters is handled correctly" {
  cd "$BATS_TEST_TMPDIR"; touch 1.1
  mkdir -p "$PYENV_ROOT"
  echo "[1-9].?*" > "$PYENV_ROOT/version"
  run pyenv-global
  assert_success "[1-9].?*"
}

@test "set PYENV_ROOT/version" {
  mkdir -p "$PYENV_ROOT/versions/1.2.3"
  run pyenv-global "1.2.3"
  assert_success
  run pyenv-global
  assert_success "1.2.3"
}

@test "fail setting invalid PYENV_ROOT/version" {
  mkdir -p "$PYENV_ROOT"
  run pyenv-global "1.2.3"
  assert_failure "pyenv: version \`1.2.3' not installed"
}
