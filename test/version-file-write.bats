#!/usr/bin/env bats

load test_helper

_setup() {
  mkdir -p "${PYENV_TEST_DIR}"
  cd "$PYENV_TEST_DIR"
}

@test "invocation without 2 arguments prints usage" {
  run pyenv-version-file-write
  assert_failure "Usage: pyenv version-file-write [-f|--force] <file> <version> [...]"
  run pyenv-version-file-write "one"
  assert_failure "Usage: pyenv version-file-write [-f|--force] <file> <version> [...]"
}

@test "setting empty version fails" {
  run pyenv-version-file-write --force ".python-version" "" 2 3
  assert_failure "pyenv: invalid empty version argument"
  assert [ ! -e ".python-version" ]
  run pyenv-version-file-write --force ".python-version" 1 "" 3
  assert_failure "pyenv: invalid empty version argument"
  assert [ ! -e ".python-version" ]
}

@test "writes versions that look like echo options literally" {
  run pyenv-version-file-write --force ".python-version" -n 3.12 -e
  assert_success ""
  assert_equal $'-n\n3.12\n-e' "$(cat .python-version)"
}

@test "an empty argument leaves an existing version file untouched" {
  echo "3.12" > .python-version
  run pyenv-version-file-write --force ".python-version" 3.13 "" 3.14
  assert_failure "pyenv: invalid empty version argument"
  assert_equal "3.12" "$(cat .python-version)"
}

@test "setting nonexistent version fails" {
  assert [ ! -e ".python-version" ]
  run pyenv-version-file-write ".python-version" "2.7.6"
  assert_failure "pyenv: version \`2.7.6' not installed"
  assert [ ! -e ".python-version" ]
}

@test "setting nonexistent version succeeds with force" {
  assert [ ! -e ".python-version" ]
  run pyenv-version-file-write --force ".python-version" "2.7.6"
  assert_success
  assert [ -e ".python-version" ]
}

@test "writes value to arbitrary file" {
  mkdir -p "${PYENV_ROOT}/versions/2.7.6"
  assert [ ! -e "my-version" ]
  run pyenv-version-file-write "${PWD}/my-version" "2.7.6"
  assert_success ""
  assert [ "$(cat my-version)" = "2.7.6" ]
}
