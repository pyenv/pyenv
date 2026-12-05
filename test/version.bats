#!/usr/bin/env bats

load test_helper

create_version() {
  mkdir -p "${PYENV_ROOT}/versions/$1"
}

_setup() {
  mkdir -p "${PYENV_ROOT}"
  cd "$PYENV_TEST_DIR"
}

@test "no version selected" {
  assert [ ! -d "${PYENV_ROOT}/versions" ]
  run pyenv-version
  assert_success "system (set by ${PYENV_ROOT}/version)"
}

@test "set by PYENV_VERSION" {
  create_version "3.3.3"
  PYENV_VERSION=3.3.3 run pyenv-version
  assert_success "3.3.3 (set by PYENV_VERSION environment variable)"
}

@test "set by local file" {
  create_version "3.3.3"
  cat > ".python-version" <<<"3.3.3"
  run pyenv-version
  assert_success "3.3.3 (set by ${PWD}/.python-version)"
}

@test "set by global file" {
  create_version "3.3.3"
  cat > "${PYENV_ROOT}/version" <<<"3.3.3"
  run pyenv-version
  assert_success "3.3.3 (set by ${PYENV_ROOT}/version)"
}

@test "set by PYENV_VERSION, one missing" {
  create_version "3.3.3"
  PYENV_VERSION=3.3.3:1.2 run pyenv-version
  assert_failure
  assert_output <<OUT
pyenv: version \`1.2' is not installed (set by PYENV_VERSION environment variable)
3.3.3 (set by PYENV_VERSION environment variable)
OUT
}

@test "set by PYENV_VERSION, two missing" {
  create_version "3.3.3"
  PYENV_VERSION=3.4.2:3.3.3:1.2 run pyenv-version
  assert_failure
  assert_output <<OUT
pyenv: version \`3.4.2' is not installed (set by PYENV_VERSION environment variable)
pyenv: version \`1.2' is not installed (set by PYENV_VERSION environment variable)
3.3.3 (set by PYENV_VERSION environment variable)
OUT
}

pyenv-version-without-stderr() {
  pyenv-version 2>/dev/null
}

@test "set by PYENV_VERSION, one missing (stderr filtered)" {
  create_version "3.3.3"
  PYENV_VERSION=3.4.2:3.3.3 run pyenv-version-without-stderr
  assert_failure
  assert_output <<OUT
3.3.3 (set by PYENV_VERSION environment variable)
OUT
}

@test "--bare prints just the name" {
  create_version "3.3.3"
  PYENV_VERSION=3.3.3 run pyenv-version --bare
  assert_success
  assert_output <<OUT
3.3.3
OUT
}

@test "version with glob characters is handled correctly" {
  cd "$BATS_TEST_TMPDIR"; touch 1.1
  PYENV_VERSION="[1-9].?*" run pyenv-version
  assert_failure
  assert_output <<OUT
pyenv: version \`[1-9].?*' is not installed (set by PYENV_VERSION environment variable)
OUT
}

@test "--complete does not run pyenv-version-name" {
  create_stub pyenv-version-name "echo unexpected >&2; exit 1"
  run pyenv-version --complete
  assert_success "--bare"
}

@test "invalid option fails without running pyenv-version-name" {
  create_stub pyenv-version-name "echo unexpected >&2; exit 1"
  run pyenv-version --invalid
  assert_failure
  assert_line 0 "Usage: pyenv version [--bare]"
  refute_line "unexpected"
}

@test "computes version origin once for multiple active versions" {
  create_version "3.10.0"
  create_version "3.11.0"
  create_version "3.12.0"
  create_stub pyenv-version-origin "echo call >> \"${PYENV_TEST_DIR}/origin-calls\"; echo test-origin"

  PYENV_VERSION=3.10.0:3.11.0:3.12.0 run pyenv-version
  assert_success <<OUT
3.10.0 (set by test-origin)
3.11.0 (set by test-origin)
3.12.0 (set by test-origin)
OUT

  run cat "${PYENV_TEST_DIR}/origin-calls"
  assert_success "call"
}

@test "still prints version when pyenv-version-origin fails" {
  create_version "3.12.0"
  create_stub pyenv-version-origin "exit 1"

  PYENV_VERSION=3.12.0 run pyenv-version
  assert_success "3.12.0 (set by )"
}
