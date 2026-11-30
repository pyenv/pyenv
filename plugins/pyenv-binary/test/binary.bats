#!/usr/bin/env bats

load test_helper

_setup() {
  local plugin_dir="${PYENV_ROOT}/plugins/pyenv-binary"
  mkdir -p "${plugin_dir}/bin" "${plugin_dir}/libexec"
  ln -s "${BATS_TEST_DIRNAME}/../bin/pyenv-binary" "${plugin_dir}/bin/pyenv-binary"
  PATH="${plugin_dir}/bin:$PATH"

  create_executable "${plugin_dir}/libexec" pyenv-binary-stub <<'STUB'
# Usage: pyenv binary stub [<args>]
# Summary: Stub subcommand
#
# Stub help text.

if [ "${1:-}" = "--complete" ]; then
  shift
  printf '%s\n' --opt-a --opt-b "$@"
else
  printf 'stub: %d args\n' "$#"
  for arg; do
    printf 'arg: %s\n' "$arg"
  done
fi
STUB
}

@test "prints help and commands when called without arguments" {
  run pyenv-binary
  assert_failure
  assert_line 0 "Usage: pyenv binary <command> [<args>]"
  assert_line "Commands:"
  assert_line "   stub"
}

@test "completions list subcommands and forward to subcommand" {
  run pyenv completions binary
  assert_success
  assert_output <<OUT
--help
stub
OUT

  run pyenv completions binary stub
  assert_success
  assert_output <<OUT
--help
--opt-a
--opt-b
OUT

  run pyenv completions binary stub extra
  assert_success
  assert_output <<OUT
--help
--opt-a
--opt-b
extra
OUT
}

@test "forwards subcommand invocation with and without arguments" {
  run pyenv-binary stub
  assert_success "stub: 0 args"

  run pyenv-binary stub foo "bar baz"
  assert_success
  assert_output <<OUT
stub: 2 args
arg: foo
arg: bar baz
OUT
}

@test "prints help for a subcommand" {
  run pyenv-binary stub --help
  assert_success
  assert_output <<OUT
Usage: pyenv binary stub [<args>]

Stub help text.
OUT

  run pyenv-binary stub -h
  assert_success
  assert_output <<OUT
Usage: pyenv binary stub [<args>]

Stub help text.
OUT
}

@test "rejects an unknown subcommand" {
  run pyenv-binary nonexistent
  assert_failure "pyenv-binary: no such command \`nonexistent'"
}
