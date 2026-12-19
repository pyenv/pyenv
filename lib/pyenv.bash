# Runtime for pyenv's built-in subcommands.
#
# The built-in subcommand `pyenv-<name>' is implemented by the function
# `_pyenv_cmd_<name>' (with characters other than letters, digits and `_'
# replaced by `_') in lib/pyenv-<name>.bash. libexec/pyenv-<name> keeps the
# help text and runs that function, and `pyenv' runs it without launching
# libexec/pyenv-<name>.
#
# Subcommands call each other through the functions below rather than by
# launching `pyenv-<name>', which takes much longer than a fork and, on
# macOS 15+, leaks kernel memory every time (#3674):
#
#   _pyenv_run <name> [<arg>...]    like `pyenv-<name> <arg>...'
#   _pyenv_exec <name> [<arg>...]   like `exec pyenv-<name> <arg>...', also
#                                   for all of a `$(...)'
#   _pyenv_try <name> [<arg>...]    like _pyenv_run, but sets _pyenv_status
#                                   instead of stopping on failure
#   _pyenv_capture <var> <name> [<arg>...]
#                                   like `<var>="$(pyenv-<name> <arg>...)"',
#                                   but sets _pyenv_status instead of stopping
#                                   on failure
#
# They run the subcommand in a subshell that starts like a new script would
# (see `_pyenv_reset_state'), or launch `pyenv-<name>' if something other than
# pyenv's own libexec/pyenv-<name> comes first in PATH (a plugin or a test
# stub). A few subcommands also provide no-subshell fast paths
# (`_pyenv_version_file' and `_pyenv_version_file_read', which set
# _pyenv_result for _pyenv_capture, and `_pyenv_versions_installed'). These
# bypass `_pyenv_reset_state', so callers must not invoke them after changing
# unexported `PYENV_*' variables or `shopt' options.
#
# Never call them where Bash ignores `set -e' (in the condition of `if',
# `while' or `until', on the left of `&&' or `||', or after `!'): Bash then
# ignores it in all of the subcommand, even in a subshell, and only a new
# process would undo that. Use _pyenv_try or _pyenv_capture there and check
# _pyenv_status. test/lib.bats checks for this.

if declare -F _pyenv_main >/dev/null; then
  return 0
fi

case "${BASH_SOURCE[0]}" in
  /*) _PYENV_LIB_DIR="${BASH_SOURCE[0]%/*}" ;;
  */*) _PYENV_LIB_DIR="${PWD%/}/${BASH_SOURCE[0]%/*}" ;;
  *) _PYENV_LIB_DIR="$PWD" ;;
esac
_PYENV_LIB_LIBEXEC_DIR="${_PYENV_LIB_DIR}/../libexec"

# Whether `pyenv-<name>' as found in PATH is this pyenv's own libexec/pyenv-<name>
# with an implementation in lib/.
_pyenv_is_own_cmd() {
  [ -n "${PATH:-}" ] || return 1
  local file="pyenv-$1" path="${PATH}:" dir
  [ -f "$_PYENV_LIB_DIR/$file.bash" ] || return 1
  while [ -n "$path" ]; do
    dir="${path%%:*}"
    path="${path#*:}"
    if [ -f "${dir:-.}/$file" ] && [ -x "${dir:-.}/$file" ]; then
      [ "${dir:-.}/$file" -ef "$_PYENV_LIB_LIBEXEC_DIR/$file" ]
      return
    fi
  done
  return 1
}

_PYENV_LIB_LOADED=:
_pyenv_load() {
  case "$_PYENV_LIB_LOADED" in
  *":$1:"* ) ;;
  * )
    source "$_PYENV_LIB_DIR/pyenv-$1.bash" || return
    _PYENV_LIB_LOADED="$_PYENV_LIB_LOADED$1:"
    ;;
  esac
}

# Start a subcommand like a new script: default IFS, `set -euo pipefail' and
# `set -x' with PYENV_DEBUG, no loaded `realpath' builtin, none of the other
# options that pyenv code changes, and without the caller's unexported PYENV_*
# and _PYENV_* variables, through which subcommands take their input from the
# environment. (Subcommands assign their other variables before use.) Only
# call this where the shell exits afterwards.
_pyenv_reset_state() {
  if [[ $- == *x* ]]; then
    { set +x; } 2>/dev/null
  fi
  enable -d realpath 2>/dev/null || true
  set +a +u # names may be declared without a value; don't export assignments below
  shopt -u nullglob dotglob extglob failglob nocaseglob nocasematch
  local _pyenv_name
  IFS=$' \t\n'
  for _pyenv_name in ${!PYENV*} ${!_PYENV*}; do
    case "$_pyenv_name" in
    _PYENV_LIB_* ) continue ;;
    esac
    if (( BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4) )); then
      [[ ${!_pyenv_name@a} == *x* ]] && continue
    else
      # No ${var@a}: whether the exported variables include one by this name
      compgen -e -X "!$_pyenv_name" "$_pyenv_name" && continue
    fi
    unset -v "$_pyenv_name" 2>/dev/null || true # fails if read-only
  done >/dev/null
  set +f +C +a -euo pipefail
  if [ -n "${PYENV_DEBUG:-}" ]; then
    set -x
  else
    set +x
  fi
}

# Run a built-in subcommand as the main code of this process.
_pyenv_main() {
  _pyenv_load "$1"
  local _pyenv_fn="_pyenv_cmd_${1//[^A-Za-z0-9_]/_}"
  shift
  "$_pyenv_fn" "$@"
}

# Run this pyenv's own subcommand in the current subshell, then exit it.
_pyenv_exec_own() {
  _pyenv_reset_state
  _pyenv_load "$1" || exit
  local _pyenv_fn="_pyenv_cmd_${1//[^A-Za-z0-9_]/_}"
  shift
  "$_pyenv_fn" "$@"
  exit
}

_pyenv_exec() {
  if _pyenv_is_own_cmd "$1"; then
    _pyenv_exec_own "$@"
  fi
  local _pyenv_cmd="pyenv-$1"
  shift
  exec "$_pyenv_cmd" "$@"
}

_pyenv_run() {
  if _pyenv_is_own_cmd "$1"; then
    _pyenv_load "$1" || return # once, outside of the subshell
    ( _pyenv_exec_own "$@" )
  else
    local _pyenv_cmd="pyenv-$1"
    shift
    command "$_pyenv_cmd" "$@"
  fi
}

_pyenv_try() {
  set +e
  _pyenv_run "$@"
  _pyenv_status=$?
  set -e
}

_pyenv_capture() {
  local _pyenv_var="$1" _pyenv_fn="_pyenv_${2//[^A-Za-z0-9_]/_}" _pyenv_result=
  shift
  if _pyenv_is_own_cmd "$1"; then
    _pyenv_load "$1" || { _pyenv_status=$?; printf -v "$_pyenv_var" '%s' ""; return "$_pyenv_status"; }
    if declare -F "$_pyenv_fn" >/dev/null; then
      shift
      set +e
      "$_pyenv_fn" "$@"
      _pyenv_status=$?
      set -e
    else
      set +e
      _pyenv_result="$(_pyenv_exec_own "$@")"
      _pyenv_status=$?
      set -e
    fi
  else
    local _pyenv_cmd="pyenv-$1"
    shift
    set +e
    _pyenv_result="$(exec "$_pyenv_cmd" "$@")"
    _pyenv_status=$?
    set -e
  fi
  printf -v "$_pyenv_var" '%s' "$_pyenv_result"
}

# Set the array _pyenv_hooks to the hook scripts for the subcommand <name>,
# as `pyenv-hooks <name>' lists them. Saves running `pyenv-hooks' when it
# wouldn't find any.
_pyenv_get_hooks() {
  local _pyenv_dirs _pyenv_dir _pyenv_out _pyenv_found= _pyenv_status
  _pyenv_hooks=()
  if _pyenv_is_own_cmd hooks; then
    if [ -z "${PYENV_NATIVE_EXT:-}" ]; then
      [ -n "${PYENV_HOOK_PATH:-}" ] || return 0
      _pyenv_dirs="${PYENV_HOOK_PATH}:"
      while [ -n "$_pyenv_dirs" ]; do
        _pyenv_dir="${_pyenv_dirs%%:*}"
        _pyenv_dirs="${_pyenv_dirs#*:}"
        [ -n "$_pyenv_dir" ] || continue
        for _pyenv_out in "$_pyenv_dir/$1"/*.bash; do
          if [ -e "$_pyenv_out" ] || [ -L "$_pyenv_out" ]; then
            _pyenv_found=1
            break 2
          fi
        done
      done
      [ -n "$_pyenv_found" ] || return 0
    fi
    _pyenv_load hooks || return
    set +e
    _pyenv_out="$(_pyenv_exec_own hooks "$1")"
    _pyenv_status=$?
    set -e
  else
    set +e
    _pyenv_out="$(exec pyenv-hooks "$1")"
    _pyenv_status=$?
    set -e
  fi
  [ "$_pyenv_status" -eq 0 ] || return "$_pyenv_status"
  local IFS=$'\n'
  _pyenv_hooks=($_pyenv_out)
}
