#!/usr/bin/env bats

load test_helper

@test "blank invocation" {
  run pyenv
  assert_failure
  assert_line 0 "$(pyenv---version)"
}

@test "invalid command" {
  run pyenv does-not-exist
  assert_failure
  assert_output "pyenv: no such command \`does-not-exist'"
}

@test "default PYENV_ROOT" {
  PYENV_ROOT= HOME=/home/mislav run pyenv root
  assert_success
  assert_output "/home/mislav/.pyenv"
}

@test "inherited PYENV_ROOT" {
  PYENV_ROOT=/opt/pyenv run pyenv root
  assert_success
  assert_output "/opt/pyenv"
}

@test "default PYENV_DIR" {
  run pyenv echo PYENV_DIR
  assert_output "$(pwd)"
}

@test "inherited PYENV_DIR" {
  dir="${BATS_TEST_TMPDIR}/myproject"
  mkdir -p "$dir"
  PYENV_DIR="$dir" run pyenv echo PYENV_DIR
  assert_output "$dir"
}

@test "relative PYENV_DIR ignores CDPATH without clearing it for subcommands" {
  cd "$BATS_TEST_TMPDIR"
  mkdir -p project other/project
  touch project/.python-version other/project/.python-version

  CDPATH="$PWD/other" PYENV_DIR=project run pyenv version-file
  assert_success "$PWD/project/.python-version"

  CDPATH="$PWD/other" PYENV_DIR=project run pyenv echo CDPATH
  assert_success "$PWD/other"
}

@test "invalid PYENV_DIR" {
  dir="${BATS_TEST_TMPDIR}/does-not-exist"
  assert [ ! -d "$dir" ]
  PYENV_DIR="$dir" run pyenv echo PYENV_DIR
  assert_failure
  assert_output "pyenv: cannot change working directory to \`$dir'"
}

@test "adds its own libexec and plugin bin dirs to PATH" {
  mkdir -p "$PYENV_ROOT"/plugins/python-build/bin
  mkdir -p "$PYENV_ROOT"/plugins/pyenv-each/bin
  run pyenv echo -F: "PATH"
  assert_success
  assert_line 0 "${BATS_TEST_DIRNAME%/*}/libexec"
  assert_line 1 "${PYENV_ROOT}/plugins/python-build/bin"
  assert_line 2 "${PYENV_ROOT}/plugins/pyenv-each/bin"
  assert_line 3 "${BATS_TEST_DIRNAME%/*}/plugins/python-build/bin"
}

@test "PYENV_HOOK_PATH preserves value from environment" {
  PYENV_HOOK_PATH=/my/hook/path:/other/hooks run pyenv echo -F: "PYENV_HOOK_PATH"
  assert_success
  assert_line 0 "/my/hook/path"
  assert_line 1 "/other/hooks"
  assert_line 2 "${PYENV_ROOT}/pyenv.d"
}

@test "PYENV_HOOK_PATH includes pyenv built-in plugins" {
  unset PYENV_HOOK_PATH
  run pyenv echo "PYENV_HOOK_PATH"
  assert_success "${PYENV_ROOT}/pyenv.d:${BATS_TEST_DIRNAME%/*}/pyenv.d:/usr/etc/pyenv.d:/usr/local/etc/pyenv.d:/etc/pyenv.d:/usr/lib/pyenv/hooks"
}

@test "fixes invalid PWD values in Bash <4.4" {
[[ ${BASH_VERSINFO[0]} -gt 4 || ( ${BASH_VERSINFO[0]} -eq 4 && ${BASH_VERSINFO[1]} -ge 4 ) ]] \
    && skip "only relevant to Bash <4.4"

    cd "$BATS_TEST_TMPDIR"
    PWD=. run pyenv echo PWD
    assert_success "$BATS_TEST_TMPDIR"
}

@test "PYENV_HOOK_PATH includes plugin hooks in install prefix after PYENV_ROOT plugins" {
  local install_prefix="${BATS_TEST_TMPDIR}/install-prefix"
  mkdir -p "${install_prefix}/libexec" \
    "${install_prefix}/plugins/sys-plugin/etc/pyenv.d" \
    "${PYENV_ROOT}/plugins/user-plugin/etc/pyenv.d"
  cp "${BATS_TEST_DIRNAME%/*}/libexec/pyenv" "${install_prefix}/libexec/pyenv"
  if [ -f "${BATS_TEST_DIRNAME%/*}/libexec/pyenv-realpath.dylib" ]; then
    cp "${BATS_TEST_DIRNAME%/*}/libexec/pyenv-realpath.dylib" "${install_prefix}/libexec/"
  fi

  unset PYENV_HOOK_PATH
  run "${install_prefix}/libexec/pyenv" echo -F: "PYENV_HOOK_PATH"
  assert_success
  assert_line 0 "${PYENV_ROOT}/pyenv.d"
  assert_line 1 "${install_prefix}/pyenv.d"
  assert_line 6 "${PYENV_ROOT}/plugins/user-plugin/etc/pyenv.d"
  assert_line 7 "${install_prefix}/plugins/sys-plugin/etc/pyenv.d"
}

@test "PYENV_HOOK_PATH does not duplicate plugin hooks when PYENV_ROOT equals install prefix" {
  local install_prefix="${BATS_TEST_TMPDIR}/install-prefix"
  mkdir -p "${install_prefix}/libexec" \
    "${install_prefix}/plugins/sys-plugin/etc/pyenv.d"
  cp "${BATS_TEST_DIRNAME%/*}/libexec/pyenv" "${install_prefix}/libexec/pyenv"
  if [ -f "${BATS_TEST_DIRNAME%/*}/libexec/pyenv-realpath.dylib" ]; then
    cp "${BATS_TEST_DIRNAME%/*}/libexec/pyenv-realpath.dylib" "${install_prefix}/libexec/"
  fi

  unset PYENV_HOOK_PATH
  PYENV_ROOT="$install_prefix" run "${install_prefix}/libexec/pyenv" echo -F: "PYENV_HOOK_PATH"
  assert_success
  local count=0 line
  for line in "${lines[@]}"; do
    if [ "$line" = "${install_prefix}/plugins/sys-plugin/etc/pyenv.d" ]; then
      count=$((count + 1))
    fi
  done
  assert_equal 1 "$count"
}

@test "PYENV_HOOK_PATH does not duplicate plugin hooks when PYENV_ROOT symlinks to install prefix" {
  local install_prefix="${BATS_TEST_TMPDIR}/install-prefix"
  local root_link="${BATS_TEST_TMPDIR}/pyenv-root-link"
  mkdir -p "${install_prefix}/libexec" \
    "${install_prefix}/plugins/sys-plugin/etc/pyenv.d"
  cp "${BATS_TEST_DIRNAME%/*}/libexec/pyenv" "${install_prefix}/libexec/pyenv"
  if [ -f "${BATS_TEST_DIRNAME%/*}/libexec/pyenv-realpath.dylib" ]; then
    cp "${BATS_TEST_DIRNAME%/*}/libexec/pyenv-realpath.dylib" "${install_prefix}/libexec/"
  fi
  ln -s "$install_prefix" "$root_link"

  unset PYENV_HOOK_PATH
  PYENV_ROOT="$root_link" run "${install_prefix}/libexec/pyenv" echo -F: "PYENV_HOOK_PATH"
  assert_success
  local count=0 line
  for line in "${lines[@]}"; do
    case "$line" in
    */plugins/sys-plugin/etc/pyenv.d )
      count=$((count + 1))
      ;;
    esac
  done
  assert_equal 1 "$count"
}
