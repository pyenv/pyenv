#!/usr/bin/env bats

load test_helper

create_command() {
  bin="${PYENV_TEST_DIR}/bin"
  mkdir -p "$bin"
  echo "$2" > "${bin}/$1"
  chmod +x "${bin}/$1"
}

@test "command with no completion support" {
  create_command "pyenv-hello" "#!$BASH
    echo hello"
  run pyenv-completions hello
  assert_success "--help"
}

@test "command with completion support" {
  create_command "pyenv-hello" "#!$BASH
# Provide pyenv completions
if [[ \$1 = --complete ]]; then
  echo hello
else
  exit 1
fi"
  run pyenv-completions hello
  assert_success
  assert_output <<OUT
--help
hello
OUT
}

@test "completes command arguments with nullglob (bash)" {
  create_command "pyenv-hello" "#!$BASH
# Provide pyenv completions
if [[ \$1 = --complete ]]; then
  shift
  echo args:\$#
  printf '%s\n' \"\$@\"
fi"
  run "$BASH" -c '
    shopt -s nullglob
    . "$_PYENV_INSTALL_PREFIX/completions/pyenv.bash"
    COMP_WORDS=(pyenv hello happy "") COMP_CWORD=3
    _pyenv
    printf "%s\n" "${COMPREPLY[@]}"'
  assert_success
  assert_output <<OUT
--help
args:1
happy
OUT
}

@test "forwards extra arguments" {
  create_command "pyenv-hello" "#!$BASH
# provide pyenv completions
if [[ \$1 = --complete ]]; then
  shift 1
  for arg; do echo \$arg; done
else
  exit 1
fi"
  run pyenv-completions hello happy world
  assert_success
  assert_output <<OUT
--help
happy
world
OUT
}

@test "completes by prefix (pwsh)" {
  command -v pwsh >/dev/null || skip "-- pwsh not installed"
  create_command "pyenv-lo" "#!$BASH"
  create_command "pyenv-hello" "#!$BASH
# Provide pyenv completions
if [[ \$1 = --complete ]]; then
  printf '%s\n' 1.2.0 3.1.2 1x2
fi"
  run pwsh -nop -noni -c '
    iex (gc "$Env:_PYENV_INSTALL_PREFIX/completions/pyenv.pwsh" -Raw)
    foreach ($line in "pyenv hel", "pyenv LO", "pyenv hello 1.2", "pyenv +") {
      "$line => $((TabExpansion2 $line $line.Length).CompletionMatches.CompletionText)."
    }
    "errors: $($Error.Count)"'
  assert_success
  assert_output <<OUT
pyenv hel => hello help.
pyenv LO => lo local.
pyenv hello 1.2 => 1.2.0.
pyenv + => .
errors: 0
OUT
}

@test "forwards completed arguments before the current word (pwsh)" {
  command -v pwsh >/dev/null || skip "-- pwsh not installed"
  create_command "pyenv-hello" "#!$BASH
# Provide pyenv completions
if [[ \$1 == --complete && \$# == 3 && \$2 == list && \$3 == 'two words' ]]; then
  printf '%s\n' alpha beta
fi"
  run pwsh -nop -noni -c '
    iex (gc "$Env:_PYENV_INSTALL_PREFIX/completions/pyenv.pwsh" -Raw)
    $line = "pyenv hello list ""two words"" "
    (TabExpansion2 $line $line.Length).CompletionMatches.CompletionText
    $line += "beta"
    (TabExpansion2 $line ($line.Length - 3)).CompletionMatches.CompletionText'
  assert_success
  assert_output <<OUT
--help
alpha
beta
beta
OUT
}
