# The `pyenv completions' subcommand. See lib/pyenv.bash.

_pyenv_cmd_completions() {
  COMMAND="${1:-}"
  if [ -z "$COMMAND" ]; then
    _pyenv_run help --usage completions >&2
    exit 1
  fi

  # Provide pyenv completions
  if [ "$COMMAND" = "--complete" ]; then
    _pyenv_exec commands
  fi

  if ! COMMAND_PATH="$(command -v "pyenv-$COMMAND")"; then
    COMMAND="sh-$COMMAND"
    COMMAND_PATH="$(command -v "pyenv-$COMMAND")"
  fi

  # --help is provided automatically
  echo --help

  if grep -iE "^([#%]|--|//) provide pyenv completions" "$COMMAND_PATH" >/dev/null; then
    shift
    if _pyenv_is_own_cmd "$COMMAND"; then
      _pyenv_exec_own "$COMMAND" --complete "$@"
    fi
    exec "$COMMAND_PATH" --complete "$@"
  fi
}
