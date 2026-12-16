#!/usr/bin/env bats

load test_helper

@test "commands" {
  run pyenv-commands
  assert_success
  assert_line "init"
  assert_line "rehash"
  assert_line "shell"
  refute_line "sh-shell"
  assert_line "echo"
}

@test "commands --sh" {
  run pyenv-commands --sh
  assert_success
  refute_line "init"
  assert_line "shell"
}

@test "commands in path with spaces" {
  path="${PYENV_TEST_DIR}/my commands"
  create_executable "$path" pyenv-sh-hello "true"

  PATH="${path}:$PATH" run pyenv-commands --sh
  assert_success
  assert_line "hello"
}

@test "commands excludes .dylib files" {
  path="${PYENV_TEST_DIR}/commands"
  create_executable "$path" pyenv-hello "true"
  create_executable "$path" pyenv-realpath.dylib "true"

  PATH="${path}:$PATH" run pyenv-commands
  assert_success
  assert_line "hello"
  refute_line "realpath.dylib"
}

@test "commands --no-sh" {
  run pyenv-commands --no-sh
  assert_success
  assert_line "init"
  refute_line "shell"
}

@test "commands only lists executable files" {
  create_path_executable pyenv-example-command "true"
  create_path_executable pyenv-sh-example-shell-command "true"
  mkdir "${PYENV_TEST_DIR}/bin/pyenv-example-directory"
  mkdir "${PYENV_TEST_DIR}/bin/pyenv-sh-example-shell-directory"
  touch "${PYENV_TEST_DIR}/bin/pyenv-example-notes"
  touch "${PYENV_TEST_DIR}/bin/pyenv-sh-example-shell-notes"
  chmod -x "${PYENV_TEST_DIR}/bin/pyenv-example-notes" "${PYENV_TEST_DIR}/bin/pyenv-sh-example-shell-notes"

  run pyenv-commands
  assert_success
  assert_line "example-command"
  assert_line "example-shell-command"
  refute_line "example-directory"
  refute_line "example-shell-directory"
  refute_line "example-notes"
  refute_line "example-shell-notes"

  run pyenv-commands --sh
  assert_success
  assert_line "example-shell-command"
  refute_line "example-shell-directory"
  refute_line "example-shell-notes"

  run pyenv-commands --no-sh
  assert_success
  assert_line "example-command"
  refute_line "example-directory"
  refute_line "example-notes"
}
