# The `pyenv shims' subcommand. See lib/pyenv.bash.

_pyenv_cmd_shims() {
  # Provide pyenv completions
  if [ "${1:-}" = "--complete" ]; then
    echo --short
    exit
  fi

  shopt -s nullglob

  for command in "${PYENV_ROOT}/shims/"*; do
    if [ "${1:-}" = "--short" ]; then
      echo "${command##*/}"
    else
      echo "$command"
    fi
  done | sort
}
