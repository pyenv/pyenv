#!/usr/bin/env bats

load test_helper

_setup() {
  PATH="$_PYENV_INSTALL_PREFIX/plugins/python-build/bin:$PATH"
  PYENV_HOOK_PATH="${_PYENV_INSTALL_PREFIX}/pyenv.d"
  package="$PYENV_ROOT/binaries/3.14.7-ubuntu-24.04-x86_64"
  mkdir -p "$package/bin" "$PYENV_ROOT/versions"
  ln -s "$package" "$PYENV_ROOT/versions/3.14.7"
}

@test "keeps a binary package until its last version is removed" {
  ln -s "$package" "$PYENV_ROOT/versions/.work"

  run pyenv-uninstall -f 3.14.7
  assert_success "pyenv: 3.14.7 uninstalled"
  assert [ -d "$PYENV_ROOT/versions/.work/bin" ]
  assert [ ! -L "$PYENV_ROOT/versions/3.14.7" ]

  run pyenv-uninstall -f .work
  assert_success "pyenv: .work uninstalled"
  assert [ ! -e "$package" ]
  assert [ ! -L "$PYENV_ROOT/versions/.work" ]
}

@test "uninstalling a shared version cannot break a virtualenv link" {
  local versions="$PYENV_ROOT/versions"
  mkdir -p "$package/envs/foo"
  ln -s "$versions/3.14.7/envs/foo" "$versions/foo"
  ln -s "$package" "$versions/work"

  run pyenv-uninstall -f 3.14.7
  assert_failure "pyenv-binary: remove virtualenv \`foo' or the other version links first"
  run pyenv-uninstall -f work
  assert_success
  assert [ -d "$versions/foo" ]
}

@test "keeps the target of a version linked from elsewhere" {
  mkdir "$BATS_TEST_TMPDIR/copy"
  ln -s "$BATS_TEST_TMPDIR/copy" "$PYENV_ROOT/versions/copy"

  run pyenv-uninstall -f copy 3.14.7
  assert_success
  assert [ -d "$BATS_TEST_TMPDIR/copy" ]
  assert [ ! -L "$PYENV_ROOT/versions/copy" ]
  assert [ ! -e "$package" ]
}

@test "removes a version linked with a relative path" {
  ln -sfn ../binaries/3.14.7-ubuntu-24.04-x86_64 "$PYENV_ROOT/versions/3.14.7"

  run pyenv-uninstall -f 3.14.7
  assert_success "pyenv: 3.14.7 uninstalled"
  assert [ ! -e "$package" ]
  assert [ ! -L "$PYENV_ROOT/versions/3.14.7" ]
}

@test "uninstall -f cleans up a dangling binary link after a failed rehash" {
  create_stub pyenv-rehash 'exit 5'
  ln -s "$BATS_TEST_TMPDIR/missing" "$PYENV_ROOT/versions/external"

  run pyenv-uninstall -f 3.14.7
  assert_equal 5 "$status"
  assert [ ! -e "$package" ]
  assert [ -L "$PYENV_ROOT/versions/3.14.7" ]

  run pyenv-uninstall -f 3.14.7 external
  assert_success
  assert [ ! -L "$PYENV_ROOT/versions/3.14.7" ]
  assert [ -L "$PYENV_ROOT/versions/external" ]
}
