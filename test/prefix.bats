#!/usr/bin/env bats

load test_helper

@test "prefix resolves python- names in arguments and the environment" {
  mkdir -p "$PYENV_ROOT/versions/3.12.6" "$PYENV_ROOT/versions/3.11.9"

  run pyenv-prefix python-3.12.6
  assert_success "$PYENV_ROOT/versions/3.12.6"

  PYENV_VERSION=python-3.12:3.11 run pyenv-prefix
  assert_success "$PYENV_ROOT/versions/3.12.6:$PYENV_ROOT/versions/3.11.9"
}

@test "prefix only removes python- from version names" {
  mkdir -p "$PYENV_ROOT/versions/3.12.6/envs/app"

  for version in python- python-. python-.. python-3.12.6/envs/app; do
    run pyenv-prefix "$version"
    assert_failure "pyenv: version \`$version' not installed"
  done

  run pyenv-prefix 3.12.6/envs/app
  assert_success "$PYENV_ROOT/versions/3.12.6/envs/app"

  mkdir -p "$PYENV_ROOT/versions/python-3.12.6/envs/app"
  run pyenv-prefix python-3.12.6/envs/app
  assert_success "$PYENV_ROOT/versions/python-3.12.6/envs/app"
}

@test "prefix accepts an installed name starting with a dash without passing it as an option" {
  mkdir -p "$PYENV_ROOT/versions/-3.12"

  run pyenv-prefix python--3.12
  assert_success "$PYENV_ROOT/versions/-3.12"

  run pyenv-prefix python--f
  assert_failure "pyenv: version \`python--f' not installed"
}

@test "prefix prefers an exact python- name to a partial match" {
  mkdir -p "$PYENV_ROOT/versions/python-3.12" "$PYENV_ROOT/versions/3.12.6"
  run pyenv-prefix python-3.12
  assert_success "$PYENV_ROOT/versions/python-3.12"
}

@test "prefix falls back to versions installed with a literal python- prefix" {
  mkdir -p "$PYENV_ROOT/versions/python-3.12.6"
  run pyenv-prefix python-3.12
  assert_success "$PYENV_ROOT/versions/python-3.12.6"
}

@test "prefix" {
  mkdir -p "${PYENV_TEST_DIR}/myproject"
  cd "${PYENV_TEST_DIR}/myproject"
  echo "1.2.3" > .python-version
  mkdir -p "${PYENV_ROOT}/versions/1.2.3"
  run pyenv-prefix
  assert_success "${PYENV_ROOT}/versions/1.2.3"
}

@test "prefix for invalid version" {
  PYENV_VERSION="1.2.3" run pyenv-prefix
  assert_failure "pyenv: version \`1.2.3' not installed"
}

@test "version with glob characters is handled correctly" {
  cd "$BATS_TEST_TMPDIR"; touch 1.1
  PYENV_VERSION="[1-9].?*" run pyenv-prefix
  assert_failure "pyenv: version \`[1-9].?*' not installed"
}

@test "prefix for system" {
  mkdir -p "${PYENV_TEST_DIR}/bin"
  touch "${PYENV_TEST_DIR}/bin/python"
  chmod +x "${PYENV_TEST_DIR}/bin/python"
  PATH="${PYENV_TEST_DIR}/libexec:$PATH" PYENV_VERSION="system" run pyenv-prefix
  assert_success "$PYENV_TEST_DIR"
}

#Arch has Python at sbin as well as bin
@test "prefix for system in sbin" {
  mkdir -p "${PYENV_TEST_DIR}/sbin"
  touch "${PYENV_TEST_DIR}/sbin/python"
  chmod +x "${PYENV_TEST_DIR}/sbin/python"
  PATH="${PYENV_TEST_DIR}/sbin:$PATH" PYENV_VERSION="system" run pyenv-prefix
  assert_success "$PYENV_TEST_DIR"
}

@test "prefix for system in /" {
  mkdir -p "${PYENV_TEST_DIR}/libexec"
  cat >"${PYENV_TEST_DIR}/libexec/pyenv-which" <<OUT
#!/bin/sh
echo /bin/python
OUT
  chmod +x "${PYENV_TEST_DIR}/libexec/pyenv-which"
  PATH="${PYENV_TEST_DIR}/libexec:$PATH" PYENV_VERSION="system" run pyenv-prefix
  assert_success "/"
  rm -f "${PYENV_TEST_DIR}/libexec/pyenv-which"
}

@test "prefix for invalid system" {
  PATH="$(path_without python python2 python3)" run pyenv-prefix system
  assert_failure "pyenv: system version not found in PATH"
}
