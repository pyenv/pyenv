#!/usr/bin/env bats

load test_helper

# Run Bash code the way pyenv code runs, with lib/pyenv.bash loaded
run_with_lib() {
  local script="${BATS_TEST_TMPDIR}/with-lib.bash"
  printf 'set -euo pipefail\nsource "%s/lib/pyenv.bash"\n%s\n' "$_PYENV_INSTALL_PREFIX" "$1" > "$script"
  run bash "$script"
}

@test "in-process subcommand stops at a failure" {
  mkdir -p "${PYENV_ROOT}/versions/3.9"
  echo "3.9" > "${PYENV_ROOT}/version"
  create_hook version-name fail.bash <<!
false
echo "not reached"
!

  # Bash 5.2 prints a spurious "pop_var_context" error to stderr when `set -e'
  # exits in sourced code in a function, so only check stdout.
  run_with_lib '_pyenv_capture out version-name 2>/dev/null; echo "status:$_pyenv_status out:$out"'
  assert_success "status:1 out:"

  run bash -c 'pyenv-version --bare 2>/dev/null'
  assert_failure ""
}

@test "_pyenv_try and _pyenv_capture report the exit status" {
  mkdir -p "$PYENV_ROOT"
  echo "3.9" > "${PYENV_ROOT}/version"

  run_with_lib '_pyenv_try prefix >/dev/null 2>&1; echo "try:$_pyenv_status"
_pyenv_capture out version-file; echo "capture:$_pyenv_status:$out"
_pyenv_capture out version-file-read "${PYENV_ROOT}/nonexistent"; echo "capture:$_pyenv_status:$out"'
  assert_success <<OUT
try:1
capture:0:${PYENV_ROOT}/version
capture:1:
OUT
}

@test "in-process subcommand does not see unexported variables of the caller" {
  mkdir -p "${PYENV_ROOT}/versions/3.9"
  echo "3.9" > "${PYENV_ROOT}/version"

  run_with_lib 'PYENV_VERSION=system; _pyenv_run version-name; _pyenv_run version-origin'
  assert_success <<OUT
3.9
${PYENV_ROOT}/version
OUT
}

@test "in-process subcommand sees exported and temporary variables of the caller" {
  mkdir -p "${PYENV_ROOT}/versions/3.9"
  echo "3.9" > "${PYENV_ROOT}/version"

  run_with_lib 'PYENV_VERSION=system _pyenv_run version-name; export PYENV_VERSION=system; _pyenv_run version-name'
  assert_success <<OUT
system
system
OUT
}

@test "in-process subcommand starts with the shell state of a new script" {
  mkdir -p "${PYENV_ROOT}/versions/3.9"
  echo "3.9" > "${PYENV_ROOT}/version"
  create_hook version-name probe.bash <<!
printf '%q %s %s\n' "\$IFS" "\$-" "\$(shopt nullglob dotglob extglob failglob | tr -s ' \t' ' ' | tr '\n' ' ')" >> "${PYENV_TEST_DIR}/probe"
!

  run pyenv-version-name
  assert_success "3.9"
  run_with_lib 'IFS=:; set -f; shopt -s nullglob dotglob extglob failglob; readonly PYENV_READONLY=1
_pyenv_run version-name; IFS=: x=($(_pyenv_exec version-name)); echo "$x"'
  assert_success <<OUT
3.9
3.9
OUT

  run cat "${PYENV_TEST_DIR}/probe"
  assert_success
  assert_equal "${#lines[@]}" 3
  assert_equal "${lines[0]}" "${lines[1]}"
  assert_equal "${lines[0]}" "${lines[2]}"
}

@test "_pyenv_exec runs a subcommand in place of the rest of the subshell" {
  mkdir -p "${PYENV_ROOT}/versions/3.9"
  echo "3.9" > "${PYENV_ROOT}/version"

  run_with_lib 'PYENV_VERSION=system
x="$(_pyenv_exec version-name; echo not reached)"; echo "$x"
x="$(_pyenv_exec version-origin)"; echo "$x"
_pyenv_capture x version-name 2>&1; echo "$_pyenv_status:$x"
PYENV_VERSION=3.8 _pyenv_capture x version-name 2>/dev/null; echo "$_pyenv_status:$x"'
  assert_success <<OUT
3.9
${PYENV_ROOT}/version
0:3.9
1:
OUT
}

@test "subcommand overridden in PATH is launched instead" {
  create_stub pyenv-version-file-read 'echo "stub:$*"; exit 3'

  run_with_lib '_pyenv_try version-file-read foo; echo "try:$_pyenv_status"
_pyenv_capture x version-file-read foo; echo "capture:$x:$_pyenv_status"'
  assert_success <<OUT
stub:foo
try:3
capture:stub:foo:3
OUT
}

@test "a libexec/pyenv-* command without lib/ implementation is launched" {
  local copy="${PYENV_TEST_DIR}/pyenv-copy"
  mkdir -p "$copy"
  cp -R "${_PYENV_INSTALL_PREFIX}/libexec" "${_PYENV_INSTALL_PREFIX}/lib" "$copy"
  printf '#!/usr/bin/env bash\necho "custom:$*"\n' > "$copy/libexec/pyenv-custom"
  chmod +x "$copy/libexec/pyenv-custom"

  run "$copy/libexec/pyenv" custom a b
  assert_success "custom:a b"
}

@test "each libexec/pyenv-* wrapper runs its lib/ implementation" {
  local file name
  for file in "${_PYENV_INSTALL_PREFIX}"/lib/pyenv-*.bash; do
    name="${file##*/pyenv-}"
    name="${name%.bash}"
    run grep -Fx "_pyenv_main $name \"\$@\"" "${_PYENV_INSTALL_PREFIX}/libexec/pyenv-$name"
    assert_success
  done
}

@test "pyenv code calls subcommands only where set -e applies" {
  # See lib/pyenv.bash. Joins continued lines, then looks for calls in conditions
  # and on the left of && and ||.
  run awk '
    { line = (cont != "" ? cont " " : "") $0 }
    /(\\|\|\||&&)[[:space:]]*$/ { cont = line; next }
    { cont = "" }
    line ~ /^[[:space:]]*#/ { next }
    line ~ /(^|[^A-Za-z_])(if|elif|while|until|!)[[:space:]][^;]*_pyenv_(run|exec|try|capture|get_hooks)[[:space:]]/ ||
    line ~ /_pyenv_(run|exec|try|capture|get_hooks)[[:space:]][^#]*(\|\||&&)/ {
      print FILENAME ": " line
    }
  ' "${_PYENV_INSTALL_PREFIX}"/lib/pyenv-*.bash "${_PYENV_INSTALL_PREFIX}/libexec/pyenv"
  assert_success ""
}
