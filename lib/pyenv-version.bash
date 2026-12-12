# The `pyenv version' subcommand. See lib/pyenv.bash.

_pyenv_cmd_version() {
  exitcode=0

  # VAR=() of unquoted value does glob expansion (against the current dir's contents) after IFS-splitting
  # which is undesired
  set -f
  _pyenv_capture version_names version-name
  exitcode=$_pyenv_status
  IFS=: PYENV_VERSION_NAMES=($version_names)
  set +f

  bare=

  for arg; do
      case "$arg" in
          --complete )
              echo --bare
              exit ;;
          --bare ) bare=1 ;;
          * )
            _pyenv_run help --usage version >&2
            exit 1
            ;;
      esac
  done
  # Bash < 4.4 treats "${v[@]}" as unset with -u for empty array
  if ((${#PYENV_VERSION_NAMES[@]})); then
    for PYENV_VERSION_NAME in "${PYENV_VERSION_NAMES[@]}"; do
      if [[ -n $bare ]]; then
        echo "$PYENV_VERSION_NAME"
      else
        echo "$PYENV_VERSION_NAME (set by $(_pyenv_exec version-origin))"
      fi
    done
  fi

  exit $exitcode
}
