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

@test "completes a shim name containing spaces as one argument (bash)" {
  mkdir -p "$PYENV_ROOT/shims"
  touch "$PYENV_ROOT/shims/my tool" "$PYENV_ROOT/shims/other tool"

  run "$BASH" -c '
    . "$_PYENV_INSTALL_PREFIX/completions/pyenv.bash"
    for prefix in my "my\\ t" "\"my"; do
      COMP_WORDS=(pyenv exec "$prefix") COMP_CWORD=2
      _pyenv
      printf "%s\n" "${COMPREPLY[@]}"
    done'
  assert_success
  assert_output <<'OUT'
my\ tool
my\ tool
my tool
OUT
}

@test "escapes shim names for the opening quote (bash)" {
  mkdir -p "$PYENV_ROOT/shims"
  touch "$PYENV_ROOT/shims/"'double "a" $5 \tool `b`' "$PYENV_ROOT/shims/single friend's tool"

  run "$BASH" -c '
    . "$_PYENV_INSTALL_PREFIX/completions/pyenv.bash"
    for prefix; do
      COMP_WORDS=(pyenv exec "$prefix") COMP_CWORD=2
      _pyenv
      printf "%s\n" "${COMPREPLY[@]}"
    done' bash '"double' "'single"
  assert_success
  assert_output <<'OUT'
double \"a\" \$5 \\tool \`b\`
single friend'\''s tool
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
