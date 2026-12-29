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
    # no executable cache
    echo "& (get-command pyenv -commandtype application) rehash"
    ;;
  fish )
    # no executable cache
    echo "command pyenv rehash"
    ;;
  bash )
    # `hash -r' fails if hashing is disabled
    echo "command pyenv rehash && if [ -o hashall ]; then hash -r; fi"
    ;;
  * )
    echo "command pyenv rehash && hash -r"
    ;;
  esac
}
