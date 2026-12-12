# The `pyenv do' subcommand. See lib/pyenv.bash.

_pyenv_cmd_do() {
  # Provide pyenv completions
  if [ "${1:-}" = "--complete" ]; then
    if [ $# -eq 1 ]; then
      echo system
      _pyenv_exec versions --bare
    fi
    _pyenv_exec exec --complete
  fi

  if [ $# -lt 2 ]; then
    _pyenv_run help --usage do >&2
    exit 1
  fi

  export PYENV_VERSION="$1"
  shift
  _pyenv_exec exec "$@"
}
