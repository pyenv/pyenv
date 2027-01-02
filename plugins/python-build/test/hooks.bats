#!/usr/bin/env bats

load test_helper

_setup() {
  export PYENV_ROOT="${BATS_TEST_TMPDIR}/pyenv"
  export HOOK_PATH="${BATS_TEST_TMPDIR}/i has hooks"
  mkdir -p "$HOOK_PATH"
}

@test "pyenv-install hooks" {
  cat > "${HOOK_PATH}/install.bash" <<OUT
before_install 'echo before: \$PREFIX'
after_install 'echo after: \$STATUS'
OUT
  stub pyenv-hooks "install : echo '$HOOK_PATH'/install.bash"
  stub pyenv-rehash "echo rehashed"

  definition="${BATS_TEST_TMPDIR}/3.6.2"
  stub pyenv-latest "echo $definition"

  cat > "$definition" <<<"echo python-build"
  run pyenv-install "$definition"

  assert_success
  assert_output <<-OUT
before: ${PYENV_ROOT}/versions/3.6.2
python-build
after: 0
rehashed
OUT
}

# Run `pyenv-install 3.6.2` with the given install hook and build definition,
# one of which is expected to send SIGINT
run_interrupted_install() {
  cat > "${HOOK_PATH}/install.bash" <<<"$1"
  stub pyenv-hooks "install : echo '$HOOK_PATH'/install.bash"
  stub pyenv-rehash true

  local definition="${BATS_TEST_TMPDIR}/3.6.2"
  stub pyenv-latest "echo $definition"
  cat > "$definition" <<<"${2:-mkdir -p \"\$PREFIX_PATH/bin\"}"

  # `bats -j' runs tests in the background where SIGINT is ignored,
  # and Bash can't trap a signal that was ignored when it started
  run perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' pyenv-install "$definition"
}

@test "pyenv-install interrupted before the build doesn't remove PREFIX from the environment" {
  export PREFIX="${BATS_TEST_TMPDIR}/outside"
  mkdir -p "$PREFIX"

  run_interrupted_install 'kill -INT $$'

  assert [ -d "${BATS_TEST_TMPDIR}/outside" ]
}

@test "pyenv-install interrupted during the build removes the incomplete version" {
  # Like Ctrl-C, signal both `pyenv-install' and `python-build'
  run_interrupted_install '' 'mkdir -p "$PREFIX_PATH/bin"; touch "$BATS_TEST_TMPDIR/build-started"; kill -INT $PPID $$'

  assert_failure
  assert [ -e "${BATS_TEST_TMPDIR}/build-started" ]
  refute [ -d "${PYENV_ROOT}/versions/3.6.2" ]
}

@test "pyenv-install interrupted after the build keeps the installed version" {
  run_interrupted_install "after_install 'kill -INT \$\$'"

  assert [ -d "${PYENV_ROOT}/versions/3.6.2/bin" ]
}

@test "pyenv-uninstall hooks" {
  cat > "${HOOK_PATH}/uninstall.bash" <<OUT
before_uninstall 'echo before: \$PREFIX'
after_uninstall 'echo after.'
rm() {
  echo "rm \$@"
  command rm "\$@"
}
OUT
  stub pyenv-hooks "uninstall : echo '$HOOK_PATH'/uninstall.bash"
  stub pyenv-rehash "echo rehashed"

  mkdir -p "${PYENV_ROOT}/versions/3.6.2"
  run pyenv-uninstall -f 3.6.2

  assert_success
  assert_output <<-OUT
before: ${PYENV_ROOT}/versions/3.6.2
rm -rf ${PYENV_ROOT}/versions/3.6.2
rehashed
pyenv: 3.6.2 uninstalled
after.
OUT

  refute [ -d "${PYENV_ROOT}/versions/3.6.2" ]
}

@test "pyenv-uninstall hooks with multiple versions" {
  cat > "${HOOK_PATH}/uninstall.bash" <<OUT
before_uninstall 'echo before: \$PREFIX'
after_uninstall 'echo after.'
rm() {
  echo "rm \$@"
  command rm "\$@"
}
OUT
  stub pyenv-hooks "uninstall : echo '$HOOK_PATH'/uninstall.bash"
  stub pyenv-rehash "echo rehashed"
  stub pyenv-rehash "echo rehashed"

  mkdir -p "${PYENV_ROOT}/versions/3.6.2"
  mkdir -p "${PYENV_ROOT}/versions/3.6.3"
  run pyenv-uninstall -f 3.6.2 3.6.3

  assert_success
  assert_output <<-OUT
before: ${PYENV_ROOT}/versions/3.6.2
rm -rf ${PYENV_ROOT}/versions/3.6.2
rehashed
pyenv: 3.6.2 uninstalled
after.
before: ${PYENV_ROOT}/versions/3.6.3
rm -rf ${PYENV_ROOT}/versions/3.6.3
rehashed
pyenv: 3.6.3 uninstalled
after.
OUT

  refute [ -d "${PYENV_ROOT}/versions/3.6.2" ]
  refute [ -d "${PYENV_ROOT}/versions/3.6.3" ]
}
