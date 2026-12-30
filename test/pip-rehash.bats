#!/usr/bin/env bats

load test_helper

copy_src_pyenvd() {
  mkdir -p "${PYENV_ROOT}"
  cp -r "${BATS_TEST_DIRNAME}/../pyenv.d" "${PYENV_ROOT}"
}

@test "pip-rehash triggered when using 'pip'" {
  export PYENV_VERSION="3.7.14"
  create_alt_executable "example"
  create_alt_executable "pip"
  copy_src_pyenvd
  run command -v example 2> /dev/null
  assert_failure
  run pyenv-exec pip install example
  assert_success
  run command -v example 2> /dev/null
  assert_success
}

@test "pip-rehash triggered when using 'pip3'" {
  export PYENV_VERSION="3.7.14"
  create_alt_executable "example"
  create_alt_executable "pip3"
  copy_src_pyenvd
  run command -v example 2> /dev/null
  assert_failure
  run pyenv-exec pip3 install example
  assert_success
  run command -v example 2> /dev/null
  assert_success
}

@test "pip-rehash triggered when using 'pip3.x'" {
  export PYENV_VERSION="3.7.14"
  create_alt_executable "example"
  create_alt_executable "pip3.7"
  copy_src_pyenvd
  run command -v example 2> /dev/null
  assert_failure
  run pyenv-exec pip3.7 install example
  assert_success
  run command -v example 2> /dev/null
  assert_success
}

@test "pip-rehash triggered when using 'python -m pip install'" {
  export PYENV_VERSION="3.7.14"
  create_alt_executable "example"
  create_alt_executable "python"
  copy_src_pyenvd
  run command -v example 2> /dev/null
  assert_failure
  run pyenv-exec python -m pip install example
  assert_success
  run command -v example 2> /dev/null
  assert_success
}

@test "a failed rehash doesn't change the exit status of a successful installation" {
  export PYENV_VERSION="3.7.14"
  create_alt_executable "conda"
  create_alt_executable "easy_install"
  create_alt_executable "pip"
  create_alt_executable "python"
  copy_src_pyenvd
  mkdir -p "${PYENV_ROOT}/shims"
  chmod -w "${PYENV_ROOT}/shims"
  skip_if_nonposix_security -w "${PYENV_ROOT}/shims"

  local command
  for command in "conda install" "easy_install" "pip install" "python -m pip install"; do
    run pyenv-exec $command example
    assert_success "pyenv: cannot rehash: ${PYENV_ROOT}/shims isn't writable"
  done
}

@test "exit status of a failed installation is preserved" {
  export PYENV_VERSION="3.7.14"
  create_alt_executable "pip" "exit 3"
  copy_src_pyenvd

  run pyenv-exec pip install example
  assert_failure
  assert_equal 3 "$status"
}
