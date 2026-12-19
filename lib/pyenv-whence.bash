# The `pyenv whence' subcommand. See lib/pyenv.bash.

_pyenv_cmd_whence() {
  # Provide pyenv completions
  if [ "${1:-}" = "--complete" ]; then
    echo --path
    _pyenv_exec shims --short
  fi

  if [ "${1:-}" = "--path" ]; then
    print_paths="1"
    shift
  else
    print_paths=
  fi

  _pyenv_whence_list() {
    local command="$1"
    _pyenv_exec versions --bare | while read -r version; do
      # No need for a full `pyenv prefix` call:
      # we have no "system" and all resolved entries
      path="${PYENV_ROOT}/versions/${version}/bin/${command}"
      if [[ -x "$path" && -f "$path" ]]; then
        [ "$print_paths" ] && echo "$path" || echo "$version"
      fi
    done
  }

  PYENV_COMMAND="${1:-}"
  if [ -z "$PYENV_COMMAND" ]; then
    _pyenv_run help --usage whence >&2
    exit 1
  fi

  result="$(_pyenv_whence_list "$PYENV_COMMAND")"
  [ -n "$result" ] && echo "$result"
}
