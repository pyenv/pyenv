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
  mkdir -p "${PYENV_ROOT}/versions/3.9"
  echo "3.9" > "${PYENV_ROOT}/version"

  run_with_lib '_pyenv_try prefix 3.8 >/dev/null 2>&1; echo "try:$_pyenv_status"
_pyenv_capture out version-file; echo "capture:$_pyenv_status:$out"
_pyenv_capture out version-file-read "${PYENV_ROOT}/nonexistent"; echo "capture:$_pyenv_status:$out"
_pyenv_capture out version-name 2>&1; echo "capture-sub:$_pyenv_status:$out"
PYENV_VERSION=3.8 _pyenv_capture out version-name 2>/dev/null; echo "capture-sub:$_pyenv_status:$out"'
  assert_success <<OUT
try:1
capture:0:${PYENV_ROOT}/version
capture:1:
capture-sub:0:3.9
capture-sub:1:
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

  unset PYENV_DEBUG
  run pyenv-version-name
  assert_success "3.9"
  run_with_lib 'exec 2>/dev/null
readonly PYENV_READONLY=1
IFS=:; shopt -s nullglob dotglob extglob failglob; set -a -f -x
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
x="$(_pyenv_exec version-origin)"; echo "$x"'
  assert_success <<OUT
3.9
${PYENV_ROOT}/version
OUT
}

@test "_pyenv_capture fast path and _pyenv_get_hooks preserve caller state" {
  mkdir -p "${PYENV_ROOT}/versions/3.9"
  echo "3.9" > "${PYENV_ROOT}/version"
  create_hook version-name noop.bash <<<'true'

  run_with_lib 'IFS=:; version=keep; dir=keep
_pyenv_capture file version-file
_pyenv_capture ver version-file-read "$file"
_pyenv_get_hooks version-name
printf "[%s]|%s|%s|%s|%s|%d\n" "$IFS" "$version" "$dir" "$file" "$ver" "${#_pyenv_hooks[@]}"'
  assert_success "[:]|keep|keep|${PYENV_ROOT}/version|3.9|1"
}

@test "in-process subcommand preserves non-1 exit status" {
  bats_require_minimum_version 1.5.0
  mkdir -p "${PYENV_ROOT}/versions/3.9"
  echo "3.9" > "${PYENV_ROOT}/version"
  create_hook version-name exit7.bash <<<'exit 7'

  run_with_lib '_pyenv_try version-name 2>/dev/null; echo "try:$_pyenv_status"
_pyenv_capture out version-name 2>/dev/null; echo "capture:$_pyenv_status"
PYENV_VERSION=3.9 _pyenv_try which nonexistent --skip-advice 2>/dev/null; echo "which-try:$_pyenv_status"
PYENV_VERSION=3.9 _pyenv_capture out which nonexistent --skip-advice 2>/dev/null; echo "which-capture:$_pyenv_status"'
  assert_success <<OUT
try:7
capture:7
which-try:127
which-capture:127
OUT

  run_with_lib '_pyenv_run version-name 2>/dev/null'
  assert_equal 7 "$status"

  PYENV_VERSION=3.9 run -127 pyenv which nonexistent --skip-advice
  assert_equal 127 "$status"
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

@test "pyenv runs plugin commands from PYENV_ROOT/plugins/*/bin" {
  create_executable "${PYENV_ROOT}/plugins/sample/bin" pyenv-sample 'echo "plugin:$*"'

  run pyenv sample a b
  assert_success "plugin:a b"
}

@test "libexec/pyenv-root wrapper runs its implementation" {
  run pyenv-root
  assert_success "$PYENV_ROOT"

  PYENV_ROOT=/opt/pyenv run pyenv-root
  assert_success "/opt/pyenv"
}

@test "pyenv <builtin> --help and sh-* --help route through help" {
  run pyenv root --help
  assert_success <<OUT
Usage: pyenv root

Display the root directory where versions and shims are kept
OUT

  run pyenv version-name --help
  assert_success
  assert_line 0 "Usage: pyenv version-name"

  run pyenv sh-shell --help
  assert_success 'pyenv help "sh-shell"'
}

@test "lib/pyenv.bash works after cd when sourced without a directory prefix" {
  mkdir -p "$PYENV_TEST_DIR"
  run bash -c 'set -euo pipefail
cd "$1/lib"
source pyenv.bash
cd "$2"
_pyenv_main root' _ "$_PYENV_INSTALL_PREFIX" "$PYENV_TEST_DIR"
  assert_success "$PYENV_ROOT"
}

@test "version-file-read prints version names resembling echo options" {
  mkdir -p "$PYENV_TEST_DIR"
  printf '%s\n' "-n" > "${PYENV_TEST_DIR}/version"
  run pyenv-version-file-read "${PYENV_TEST_DIR}/version"
  assert_success "-n"

  printf '%s\n' "-e" > "${PYENV_TEST_DIR}/version"
  run pyenv-version-file-read "${PYENV_TEST_DIR}/version"
  assert_success "-e"
}

@test "pyenv-versions pure-Bash realpath fallback does not shadow external realpath in hooks" {
  mkdir -p "${PYENV_ROOT}/versions/3.9"
  echo "3.9" > "${PYENV_ROOT}/version"
  create_path_executable realpath 'echo "external:$*"'
  create_hook version-name check-realpath.bash <<!
printf '%s:%s\n' "\$(type -t realpath)" "\$(realpath -e sample)" > "${PYENV_TEST_DIR}/realpath.out"
!

  # Exercise the pure-Bash fallback even when the native realpath builtin is built.
  if [ -f "${_PYENV_INSTALL_PREFIX}/libexec/pyenv-realpath.dylib" ]; then
    local copy="${PYENV_TEST_DIR}/pyenv-copy"
    mkdir -p "$copy"
    cp -R "${_PYENV_INSTALL_PREFIX}/libexec" "${_PYENV_INSTALL_PREFIX}/lib" "$copy"
    rm -f "$copy/libexec/pyenv-realpath.dylib"
    PYENV_NATIVE_EXT= PATH="$copy/libexec:$PATH" run "$copy/libexec/pyenv-versions"
  else
    run pyenv-versions
  fi
  assert_success

  run cat "${PYENV_TEST_DIR}/realpath.out"
  assert_success "file:external:-e sample"
}

@test "native realpath builtin does not leak into hooks" {
  [ -f "${_PYENV_INSTALL_PREFIX}/libexec/pyenv-realpath.dylib" ] && [[ $(type -t realpath) == builtin ]] || skip "native realpath builtin not built"
  export PYENV_NATIVE_EXT=1

  create_alt_executable_in_version "3.9" "python" 'echo ok'
  ln -s 3.9 "${PYENV_ROOT}/versions/3.9-alias"
  echo "3.9" > "${PYENV_ROOT}/version"
  create_path_executable realpath 'echo "external:$*"'
  create_hook exec check-realpath.bash <<!
printf 'exec:%s:%s\n' "\$(type -t realpath)" "\$(realpath --relative-to=/usr /usr/bin)" >> "${PYENV_TEST_DIR}/realpath.out"
!
  create_hook version-name check-realpath.bash <<!
printf 'version-name:%s:%s\n' "\$(type -t realpath)" "\$(realpath --relative-to=/usr /usr/bin)" >> "${PYENV_TEST_DIR}/realpath.out"
!

  PYENV_HOOK_PATH= run pyenv exec python
  assert_success "ok"

  run pyenv-rehash
  assert_success
  PYENV_HOOK_PATH= run "${PYENV_ROOT}/shims/python"
  assert_success "ok"

  PYENV_HOOK_PATH= run pyenv versions --skip-aliases
  assert_success
  assert_line "* 3.9 (set by ${PYENV_ROOT}/version)"
  refute_line "  3.9-alias --> 3.9"

  run pyenv-versions --skip-aliases
  assert_success
  assert_line "* 3.9 (set by ${PYENV_ROOT}/version)"
  refute_line "  3.9-alias --> 3.9"

  run cat "${PYENV_TEST_DIR}/realpath.out"
  assert_success <<OUT
version-name:file:external:--relative-to=/usr /usr/bin
exec:file:external:--relative-to=/usr /usr/bin
version-name:file:external:--relative-to=/usr /usr/bin
exec:file:external:--relative-to=/usr /usr/bin
version-name:file:external:--relative-to=/usr /usr/bin
version-name:file:external:--relative-to=/usr /usr/bin
OUT
}

@test "_pyenv_versions_installed lists version directories and preserves caller shell options" {
  mkdir -p "${PYENV_ROOT}/versions"
  run_with_lib '_pyenv_load versions
shopt -s dotglob nullglob; set -f
_pyenv_versions_installed
printf "empty:%d:%s:%s:%s\n" "${#_pyenv_result[@]}" \
  "$(shopt -q dotglob && echo on || echo off)" \
  "$(shopt -q nullglob && echo on || echo off)" \
  "$([[ $- == *f* ]] && echo on || echo off)"'
  assert_success "empty:0:on:on:on"

  mkdir -p "${PYENV_ROOT}/versions/3.9"
  touch "${PYENV_ROOT}/versions/not-a-dir"
  ln -s "${PYENV_ROOT}/versions/3.9" "${PYENV_ROOT}/versions/alias"
  run_with_lib '_pyenv_load versions
shopt -u dotglob nullglob; set +f
_pyenv_versions_installed
printf "%s\n" "${_pyenv_result[@]}" | sort
printf "opts:%s:%s:%s\n" \
  "$(shopt -q dotglob && echo on || echo off)" \
  "$(shopt -q nullglob && echo on || echo off)" \
  "$([[ $- == *f* ]] && echo on || echo off)"'
  assert_success <<OUT
3.9
alias
opts:off:off:off
OUT
}

@test "pyenv code calls subcommands only where set -e applies" {
  # See lib/pyenv.bash. Joins continued lines, then looks for calls in conditions
  # and on the left of && and ||.
  run awk '
    FNR == 1 { cont = "" }
    /^[[:space:]]*#/ { next }
    { line = (cont != "" ? cont " " : "") $0 }
    /(\|\||&&)[[:space:]]*$|\\$/ { cont = line; next }
    { cont = "" }
    line ~ /(^|[^A-Za-z_])(if|elif|while|until|!)[[:space:]][^;]*_pyenv_(run|exec|exec_own|try|capture|get_hooks)[[:space:]]/ ||
    line ~ /_pyenv_(run|exec|exec_own|try|capture|get_hooks)[[:space:]][^#]*(\|\||&&)/ {
      print FILENAME ":" FNR ": " line
    }
  ' "${_PYENV_INSTALL_PREFIX}"/lib/pyenv-*.bash "${_PYENV_INSTALL_PREFIX}/libexec/pyenv"
  assert_success ""
}
