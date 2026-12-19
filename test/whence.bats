#!/usr/bin/env bats

load test_helper

@test "finds versions where present" {
  create_alt_executable_in_version "2.7" "python"
  create_alt_executable_in_version "2.7" "fab"
  create_alt_executable_in_version "3.4" "python"
  create_alt_executable_in_version "3.4" "py.test"

  run pyenv-whence python
  assert_success
  assert_output <<OUT
2.7
3.4
OUT

  run pyenv-whence fab
  assert_success "2.7"

  run pyenv-whence py.test
  assert_success "3.4"
}

@test "ignores directories and includes symlinks to executables" {
  mkdir -p "${PYENV_ROOT}/versions/3.11/bin/demo"
  create_alt_executable_in_version "3.12" "real-demo"
  ln -s real-demo "${PYENV_ROOT}/versions/3.12/bin/demo"

  run pyenv-whence demo
  assert_success "3.12"

  run pyenv-whence --path demo
  assert_success "${PYENV_ROOT}/versions/3.12/bin/demo"
}
