# Lists the hook scripts of a pyenv command. This file is sourced, not run:
# the commands that run hooks call `pyenv_hook_scripts' instead of starting
# a separate `pyenv-hooks' process for every call.

_pyenv_hooks_libexec="${BASH_SOURCE%/*}/../libexec"

# Prints the real path of each argument. It runs in a subshell, so neither
# the realpath builtin nor its fallback ends up in the calling command or in
# the hook scripts it sources.
_pyenv_hooks_realpath() {
  if ! enable -f "${_pyenv_hooks_libexec}"/pyenv-realpath.dylib realpath 2>/dev/null; then
    if [ -n "${PYENV_NATIVE_EXT:-}" ]; then
      echo "pyenv: failed to load \`realpath' builtin" >&2
      return 1
    fi

    local READLINK
    READLINK="$(type -P readlink || true)"
    if [ -z "$READLINK" ]; then
      echo "pyenv: cannot find readlink - are you missing GNU coreutils?" >&2
      return 1
    fi

    resolve_link() {
      "$READLINK" "$1"
    }

    realpath() {
      local path="$1"
      local name
      # Use a subshell to avoid changing the current path
      (
      while [ -n "$path" ]; do
        name="${path##*/}"
        [ "$name" = "$path" ] || cd "${path%/*}"
        path="$(resolve_link "$name" || true)"
      done

      echo "${PWD}/$name"
      )
    }
  fi

  local script
  for script in "$@"; do
    realpath "$script"
  done
}

# pyenv_hook_scripts <command>
# Sets the array PYENV_HOOK_SCRIPTS to the hook scripts of <command>: each
# `<path>/<command>/*.bash' for the paths in PYENV_HOOK_PATH, in that order,
# with symlinks resolved. Starts no process when there are none.
pyenv_hook_scripts() {
  local command="$1"
  local hook_path script resolved restore_nullglob=
  local -a hook_paths
  local -a found
  local count=0

  PYENV_HOOK_SCRIPTS=()
  IFS=: read -r -a hook_paths <<< "${PYENV_HOOK_PATH:-}"

  if ! shopt -q nullglob; then
    shopt -s nullglob
    restore_nullglob=1
  fi
  # Bash < 4.4 treats an empty array as unset with -u
  for hook_path in ${hook_paths[@]+"${hook_paths[@]}"}; do
    for script in "$hook_path/$command"/*.bash; do
      found[count]="$script"
      count=$((count + 1))
    done
  done
  if [ -n "$restore_nullglob" ]; then
    shopt -u nullglob
  fi

  if [ "$count" -eq 0 ]; then
    return 0
  fi
  resolved="$(_pyenv_hooks_realpath "${found[@]}")" || return
  local IFS=$'\n'
  PYENV_HOOK_SCRIPTS=($resolved)
}
