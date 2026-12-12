# The `pyenv sh-rehash' subcommand. See lib/pyenv.bash.

_pyenv_cmd_sh_rehash() {
  # Provide pyenv completions
  if [ "${1:-}" = "--complete" ]; then
    _pyenv_exec rehash --complete
  fi

  shell="$(basename "${PYENV_SHELL:-${SHELL:-}}")"

  # When pyenv shell integration is enabled, delegate to pyenv-rehash,
  # then tell the shell to empty its command lookup cache.
  case "$shell" in
  pwsh)
    echo "& (get-command pyenv -commandtype application) rehash"
    ;;
  *)
    echo "command pyenv rehash"
  esac

  case "$shell" in
  fish | pwsh )
    # no executable cache
    ;;
  * )
    echo "hash -r 2>/dev/null || true"
    ;;
  esac
}
