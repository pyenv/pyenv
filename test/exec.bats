#!/usr/bin/env bats

load test_helper

@test "fails with invalid version" {
  bats_require_minimum_version 1.5.0
  export PYENV_VERSION="3.4"
  run -127 pyenv-exec nonexistent
  assert_failure <<EOF
pyenv: version \`3.4' is not installed (set by PYENV_VERSION environment variable)
pyenv: nonexistent: command not found
EOF
}

@test "fails with invalid version set from file" {
  bats_require_minimum_version 1.5.0
  mkdir -p "$PYENV_TEST_DIR"
  cd "$PYENV_TEST_DIR"
  echo 2.7 > .python-version
  run -127 pyenv-exec nonexistent
  assert_failure <<EOF
pyenv: version \`2.7' is not installed (set by $PWD/.python-version)
pyenv: nonexistent: command not found
EOF
}

@test "computes the version name once" {
  create_hook version-name count.bash <<!
echo call >> "${PYENV_TEST_DIR}/version-name-calls"
!
  mkdir -p "$PYENV_ROOT"
  echo 3.4 > "${PYENV_ROOT}/version"
  create_alt_executable_in_version "3.4" "python" "echo ok"

  run pyenv-exec python
  assert_success "ok"
  run cat "${PYENV_TEST_DIR}/version-name-calls"
  assert_success "call"
}

@test "completes with names of executables" {
  export PYENV_VERSION="3.4"
  create_alt_executable "fab"
  create_alt_executable "python"

  pyenv-rehash
  run pyenv-completions exec
  assert_success
  assert_output <<OUT
--help
--environment
fab
python
OUT
}

@test "carries original IFS within hooks" {
  create_hook exec hello.bash <<SH
hellos=(\$(printf "hello\\tugly world\\nagain"))
echo HELLO="\$(printf ":%s" "\${hellos[@]}")"
SH

  export PYENV_VERSION=system
  IFS=$' \t\n' run pyenv-exec env
  assert_success
  assert_line "HELLO=:hello:ugly:world:again"
}

@test "forwards all arguments" {
  export PYENV_VERSION="3.4"
  create_alt_executable "python" <<SH
#!$BASH
echo \$0
for arg; do
  # hack to avoid bash builtin echo which can't output '-e'
  printf "  %s\\n" "\$arg"
done
SH

  run pyenv-exec python -w "/path to/python script.rb" -- extra args
  assert_success
  assert_output <<OUT
${PYENV_ROOT}/versions/3.4/bin/python
  -w
  /path to/python script.rb
  --
  extra
  args
OUT
}

@test "sys.executable with system version (#98)" {
  create_path_executable "python3" "echo system"

  system_python="$(python3 </dev/null)"
  assert_equal "${system_python}" "system"

  export PYENV_VERSION="custom"
  create_alt_executable "python3" "echo custom"

  pyenv-rehash

  custom_python="$(pyenv-exec python3)"
  assert_equal "${custom_python}" "custom"
}

@test 'PATH is not modified with system Python' {
  # Create a wrapper executable that verifies PATH.
  create_alt_executable_in_version "custom" "python3" <<!
[[ \$PATH == "\${PYENV_ROOT}/versions/custom/bin:"* ]] \
  || { echo "unexpected:\$PATH"; exit 2;}
!
  pyenv-rehash

  # Path is not modified with system Python.
  create_path_executable "python3" "echo \$PATH"

  pyenv-rehash
  run pyenv-exec python3
  assert_success "$PATH"

  # Path is modified with custom Python.
  PYENV_VERSION=custom run pyenv-exec python3
  assert_success

  # Path is modified with custom:system Python.
  PYENV_VERSION=custom:system run pyenv-exec python3
  assert_success

  # Path is not modified with system:custom Python.
  PYENV_VERSION=system:custom run pyenv-exec python3
  assert_success "$PATH"
}

@test "sets/adds to _PYENV_SHIM_PATHS_{PROGRAM} when _PYENV_SHIM_PATH is set, unsets _PYENV_SHIM_PATH" {
  progname='123;wacky-prog.name ^%$#'
  envvarname="_PYENV_SHIM_PATHS_123_WACKY_PROG_NAME_____"
  create_path_executable "$progname" <<!
echo $envvarname="\$$envvarname"
echo _PYENV_SHIM_PATH="\$_PYENV_SHIM_PATH"
!
  _PYENV_SHIM_PATH=/unusual/shim/location run pyenv-exec "$progname"
  assert_success
  assert_output <<!
$envvarname=/unusual/shim/location
_PYENV_SHIM_PATH=
!

  eval "export ${envvarname}=/another/shim/location"
  _PYENV_SHIM_PATH=/unusual/shim/location run pyenv-exec "$progname"
  assert_success
  assert_output <<!
$envvarname=/unusual/shim/location:/another/shim/location
_PYENV_SHIM_PATH=
!
}

@test "--environment sets envvars in Linux" {
  export PYENV_VERSION="test"
  create_alt_executable print_env <<!
#!$BASH
echo PYTHONHOME="\$PYTHONHOME"
echo LD_LIBRARY_PATH="\$LD_LIBRARY_PATH"
!
  create_path_executable uname "echo Linux"

  LD_LIBRARY_PATH= run pyenv-exec -N print_env
  assert_output_glob <<!
PYTHONHOME=*/test
LD_LIBRARY_PATH=*/test/lib
!

  LD_LIBRARY_PATH=/foo/bar run pyenv-exec -N print_env
  assert_output_glob <<!
PYTHONHOME=*/test
LD_LIBRARY_PATH=*/test/lib:/foo/bar
!
}

@test "--environment sets envvars in macOS" {
  if [[ $(uname -s) == "Darwin" && $BASH == "/bin/bash" \
      && $(LC_ALL=C csrutil status) == *"enabled." ]]; then
    skip "macOS with Bash covered by SIP"
  fi

  export PYENV_VERSION="test"
  create_alt_executable print_env <<!
#!$BASH
echo PYTHONHOME="\$PYTHONHOME"
echo DYLD_LIBRARY_PATH="\$DYLD_LIBRARY_PATH"
!
  create_path_executable uname "echo Darwin"

  DYLD_LIBRARY_PATH= run pyenv-exec -N print_env
  assert_output_glob <<!
PYTHONHOME=*/test
DYLD_LIBRARY_PATH=*/test/lib
!


  DYLD_LIBRARY_PATH=/foo/bar run pyenv-exec -N print_env
  assert_output_glob <<!
PYTHONHOME=*/test
DYLD_LIBRARY_PATH=*/test/lib:/foo/bar
!
}

@test "pyenv exec runs nested subcommands in-process with hooks and prefix resolution" {
  create_alt_executable_in_version "3.12.4" "python3" 'echo "ran:$PYENV_VERSION:$*"'
  mkdir -p "$PYENV_ROOT"
  echo "3.12" > "${PYENV_ROOT}/version"

  create_hook version-name record.bash <<!
echo "version-name:\$PYENV_VERSION" >> "${PYENV_TEST_DIR}/hook.log"
!
  create_hook which record.bash <<!
echo "which:\$version:\$PYENV_COMMAND" >> "${PYENV_TEST_DIR}/hook.log"
!
  create_hook exec record.bash <<!
echo "exec:\$PYENV_VERSION:\$PYENV_COMMAND" >> "${PYENV_TEST_DIR}/hook.log"
!

  PYENV_HOOK_PATH= run pyenv exec python3 -c pass
  assert_success "ran:3.12.4:-c pass"

  run cat "${PYENV_TEST_DIR}/hook.log"
  assert_success <<OUT
version-name:3.12
which:3.12.4:python3
exec:3.12.4:python3
OUT
}

@test "pyenv exec isolates exit inside a which hook" {
  create_alt_executable_in_version "3.12.4" "python3" 'echo "v3124:$*"'
  create_alt_executable_in_version "3.12.5" "python3" 'echo "v3125:$*"'
  create_hook which early-exit.bash <<!
echo ran > "${PYENV_TEST_DIR}/which-hook-ran"
echo "${PYENV_ROOT}/versions/3.12.5/bin/python3"
exit 0
!

  PYENV_HOOK_PATH= PYENV_VERSION=3.12.4 run pyenv exec python3 hello
  assert_success "v3125:hello"
  run cat "${PYENV_TEST_DIR}/which-hook-ran"
  assert_success "ran"
}

@test "pyenv exec honors PYENV_VERSION overridden by a version-name hook" {
  create_alt_executable_in_version "2.7.11" "python3" 'echo "v27:$PYENV_VERSION"'
  create_alt_executable_in_version "3.12.4" "python3" 'echo "v312:$PYENV_VERSION"'
  create_hook version-name override.bash <<<'PYENV_VERSION=3.12.4'

  PYENV_HOOK_PATH= PYENV_VERSION=2.7.11 run pyenv exec python3
  assert_success "v312:3.12.4"
}

@test "pyenv-exec respects PATH overrides for subcommands" {
  create_alt_executable_in_version "3.4" "python" 'echo "v34:$PYENV_VERSION"'
  create_stub pyenv-version-name 'echo "3.4"'

  PYENV_VERSION= run pyenv-exec python
  assert_success "v34:3.4"
}

# A copy of pyenv whose scripts log their name to $PYENV_TEST_TRACE when launched
create_traced_copy() {
  local copy="${PYENV_TEST_DIR}/pyenv-copy" script
  mkdir -p "$copy"
  cp -R "${_PYENV_INSTALL_PREFIX}/libexec" "${_PYENV_INSTALL_PREFIX}/lib" "$copy"
  for script in "$copy/libexec"/pyenv*; do
    [ -f "$script" ] && [ -x "$script" ] || continue
    [[ "$script" == *.dylib ]] && continue
    awk 'NR==1 {print; print "[ -n \"${PYENV_TEST_TRACE:-}\" ] && [ \"${BASH_SOURCE[0]}\" = \"$0\" ] && echo \"${0##*/}\" >> \"$PYENV_TEST_TRACE\""; next} {print}' \
      "$script" > "$script.tmp"
    mv "$script.tmp" "$script"
    chmod +x "$script"
  done
}

@test "pyenv exec does not launch nested pyenv subcommand scripts" {
  local copy="${PYENV_TEST_DIR}/pyenv-copy"
  local trace_log="${PYENV_TEST_DIR}/trace.log"
  create_traced_copy

  create_alt_executable_in_version "3.12.4" "python3" 'echo "ok:$*"'
  mkdir -p "$PYENV_ROOT"
  echo "3.12" > "${PYENV_ROOT}/version"

  PYENV_TEST_TRACE="$trace_log" run "$copy/libexec/pyenv" exec python3 -c pass
  assert_success "ok:-c pass"

  run cat "$trace_log"
  assert_success "pyenv"
}

@test "a shim launches no pyenv script" {
  local copy="${PYENV_TEST_DIR}/pyenv-copy"
  local trace_log="${PYENV_TEST_DIR}/trace.log"
  create_traced_copy

  create_alt_executable_in_version "3.12.4" "python3" 'echo "ok:$*"'
  mkdir -p "$PYENV_ROOT"
  echo "3.12" > "${PYENV_ROOT}/version"
  PATH="$copy/libexec:$PATH" run pyenv rehash
  assert_success
  run grep -Fx "  source \"$copy/libexec/pyenv\" exec \"\$program\" \"\$@\"" "${PYENV_ROOT}/shims/python3"
  assert_success

  PYENV_TEST_TRACE="$trace_log" run "${PYENV_ROOT}/shims/python3" -c pass
  assert_success "ok:-c pass"
  assert [ ! -e "$trace_log" ]
}

@test "a shim launches a pyenv without lib/" {
  local copy="${PYENV_TEST_DIR}/pyenv-copy"
  mkdir -p "$copy"
  cp -R "${_PYENV_INSTALL_PREFIX}/libexec" "${_PYENV_INSTALL_PREFIX}/lib" "$copy"

  create_alt_executable_in_version "3.12.4" "python3" 'echo "ok:$*"'
  PATH="$copy/libexec:$PATH" run pyenv rehash
  assert_success
  # As after going back to a version of pyenv without lib/
  rm -r "$copy/lib"
  printf '#!/usr/bin/env bash\necho "launched:$*"\n' > "$copy/libexec/pyenv"

  run "${PYENV_ROOT}/shims/python3" -c pass
  assert_success "launched:exec python3 -c pass"
}
