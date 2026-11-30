#!/usr/bin/env bats

load test_helper

@test "prints help and commands when called without arguments" {
  run pyenv-binary
  assert_failure
  assert_line 0 "Usage: pyenv binary <command> [<args>]"
  assert_line "Commands:"
  assert_line "   find"
  assert_line "   install"
  assert_line "   save"
}

@test "completions list subcommands and forward to subcommand" {
  run pyenv completions binary
  assert_success
  assert_line 0 "--help"
  assert_line "find"
  assert_line "install"
  assert_line "save"

  run pyenv completions binary save
  assert_success
  assert_line 0 "--help"
  assert_line "--name"
  assert_line "--source-version"
}

@test "forwards subcommand invocation without extra arguments" {
  run pyenv-binary save
  assert_failure "Usage: pyenv binary save <version> [<output-dir>] [--name <name>] [--source-version <version>]"
}

@test "prints help for a subcommand" {
  run pyenv-binary save --help
  assert_success
  assert_line 0 "Usage: pyenv binary save <version> [<output-dir>] [--name <name>] [--source-version <version>]"

  run pyenv-binary save -h
  assert_success
  assert_line 0 "Usage: pyenv binary save <version> [<output-dir>] [--name <name>] [--source-version <version>]"
}

@test "rejects an unknown subcommand" {
  run pyenv-binary nonexistent
  assert_failure "pyenv-binary: no such command \`nonexistent'"
}
