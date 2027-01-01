# The `pyenv global' subcommand. See lib/pyenv.bash.

_pyenv_cmd_global() {
  # Provide pyenv completions
  if [ "${1:-}" = "--complete" ]; then
    echo system
    _pyenv_exec versions --bare
  fi

  versions=("$@")
  PYENV_VERSION_FILE="${PYENV_ROOT}/version"

  if ((${#versions[@]})); then
    _pyenv_exec version-file-write "$PYENV_VERSION_FILE" "${versions[@]}"
  else
    OLDIFS="$IFS"
    # VAR=() of unquoted value does glob expansion (against the current dir's contents) after IFS-splitting
    # which is undesired
    _pyenv_capture version_names version-file-read "$PYENV_VERSION_FILE"
    [ "$_pyenv_status" -eq 0 ] || _pyenv_capture version_names version-file-read "${PYENV_ROOT}/global"
    [ "$_pyenv_status" -eq 0 ] || _pyenv_capture version_names version-file-read "${PYENV_ROOT}/default"
    [ "$_pyenv_status" -eq 0 ] || version_names=system
    set -f
    IFS=: versions=($version_names)
    set +f
    IFS="$OLDIFS"
    for version in "${versions[@]}"; do
      echo "$version"
    done
  fi
}
