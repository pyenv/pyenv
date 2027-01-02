#!/usr/bin/env bats

load test_helper

run_pypy_7_3_23() {
  run bash -c '
    pypy_architecture() { printf "%s\n" "$PYPY_TEST_ARCH"; }
    require_osx_version() { return 1; }
    colorize() { printf "%s" "$2"; }
    install_package() { printf "selected %s %s\n" "$1" "$2"; }
    source "$1"
  ' bash "$BATS_TEST_DIRNAME/../share/python-build/pypy3.11-7.3.23"
}

@test "PyPy 7.3.23 stops if there is no binary for the architecture" {
  export PYPY_TEST_ARCH=freebsd64
  run_pypy_7_3_23
  assert [ "$status" -eq 1 ]
  assert_output_contains "binary distribution of PyPy is not available for freebsd64."
  [[ "$output" != *"command not found"* ]]
  [[ "$output" != *"selected "* ]]
}

@test "PyPy 7.3.23 stops if macOS is too old for the binary" {
  export PYPY_TEST_ARCH=osx64
  run_pypy_7_3_23
  assert [ "$status" -eq 1 ]
  assert_output_contains "binary distribution of PyPy is not available for osx64, OS X < 10.15."
  [[ "$output" != *"command not found"* ]]
  [[ "$output" != *"selected "* ]]
}

@test "PyPy 7.3.23 selects the supported Linux binary" {
  export PYPY_TEST_ARCH=linux64
  run_pypy_7_3_23
  assert_success "selected pypy3.11-v7.3.23-linux64 https://downloads.python.org/pypy/pypy3.11-v7.3.23-linux64.tar.bz2#16f9f56e82d1f4ec95a324c1a8cacfd78afc7f0656c0a809a18725ef4391453a"
}
