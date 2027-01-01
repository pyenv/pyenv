# The `pyenv hooks' subcommand. See lib/pyenv.bash.

_pyenv_cmd_hooks() {
  # Provide pyenv completions
  if [ "${1:-}" = "--complete" ]; then
    echo exec
    echo rehash
    echo version-name
    echo version-origin
    echo which
    exit
  fi

  PYENV_COMMAND="${1:-}"
  if [ -z "$PYENV_COMMAND" ]; then
    _pyenv_run help --usage hooks >&2
    exit 1
  fi

  if enable -f "$_PYENV_LIB_LIBEXEC_DIR"/pyenv-realpath.dylib realpath 2>/dev/null; then
    _pyenv_hooks_realpath() {
      builtin realpath "$1"
    }
  else
    if [ -n "${PYENV_NATIVE_EXT:-}" ]; then
      echo "pyenv: failed to load \`realpath' builtin" >&2
      exit 1
    fi


    READLINK="$(type -P readlink || true)"

    if [ -z "$READLINK" ]; then
      echo "pyenv: cannot find readlink - are you missing GNU coreutils?" >&2
      exit 1
    fi

    _pyenv_hooks_resolve_link() {
      "$READLINK" "$1"
    }

    _pyenv_hooks_realpath() {
      local path="$1"
      local name
      # Use a subshell to avoid changing the current path
      (
      while [ -n "$path" ]; do
        name="${path##*/}"
        [ "$name" = "$path" ] || cd "${path%/*}"
        # Only a symlink needs resolving; this saves running readlink
        if [ -L "$name" ]; then
          path="$(_pyenv_hooks_resolve_link "$name" || true)"
        else
          path=
        fi
      done

      echo "${PWD}/$name"
      )
    }
  fi

  IFS=: read -r -a hook_paths <<< "${PYENV_HOOK_PATH:-}"

  shopt -s nullglob
  # Bash < 4.4 treats an empty array as unset with -u
  for path in "${hook_paths[@]+"${hook_paths[@]}"}"; do
    for script in "$path/$PYENV_COMMAND"/*.bash; do
      _pyenv_hooks_realpath "$script"
    done
  done
  shopt -u nullglob
}
