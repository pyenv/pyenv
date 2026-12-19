# The `pyenv version-name' subcommand. See lib/pyenv.bash.

_pyenv_cmd_version_name() {
  FORCE=
  while [[ $# -gt 0 ]]
  do
      case "$1" in
          -f|--force)
              FORCE=1
              shift
              ;;
          *)
              break
              ;;
      esac
  done


  if [ -z "${PYENV_VERSION:-}" ]; then
    _pyenv_capture PYENV_VERSION_FILE version-file
    [ "$_pyenv_status" -eq 0 ] || exit "$_pyenv_status"
    _pyenv_capture PYENV_VERSION version-file-read "$PYENV_VERSION_FILE"
  fi

  _pyenv_get_hooks version-name
  scripts=("${_pyenv_hooks[@]+"${_pyenv_hooks[@]}"}")
  # bash < 4.4 (incl. macOS's 3.2) treats an empty array as unbound under set -u,
  # and hooks are third-party code, so relax nounset while sourcing them
  set +u
  for script in "${scripts[@]}"; do
    source "$script"
  done
  set -u

  if [[ -z ${PYENV_VERSION:-} || $PYENV_VERSION == "system" ]]; then
    echo "system"
    exit
  fi

  _pyenv_version_exists() {
    local version="$1"
    [ -d "${PYENV_ROOT}/versions/${version}" ]
  }

  versions=()
  OLDIFS="$IFS"
  { IFS=:
    any_not_installed=
    normalization_done=
    # Unquoted $VAR does glob expansion (against the current dir's contents) after IFS-splitting
    # which is undesired
    set -f
    for version in ${PYENV_VERSION}; do
      # Remove the explicit 'python-' prefix from versions like 'python-3.12'.
      normalised_version="${version#python-}"
      [[ $version != "${normalised_version}" ]] && normalization_done=1
      if [[ $version == "system" ]] || _pyenv_version_exists "${normalised_version}" ; then
        versions+=("${normalised_version}")
        continue
      elif [[ -n $normalization_done ]] && _pyenv_version_exists "${version}"; then
        versions+=("${version}")
        continue
      fi
      _pyenv_capture resolved_version latest -b "${normalised_version}"
      if [ "$_pyenv_status" -ne 0 ] && [[ -n $normalization_done ]]; then
        _pyenv_capture resolved_version latest -b "${version}"
      fi
      if [ "$_pyenv_status" -eq 0 ]; then
        versions+=("${resolved_version}")
      elif [[ -n $FORCE ]]; then
        versions+=("${normalised_version}")
      else
        echo "pyenv: version \`$version' is not installed (set by $(_pyenv_exec version-origin))" >&2
        any_not_installed=1
      fi
    done
    set +f
  }
  IFS="$OLDIFS"

  OLDIFS="$IFS"
  { IFS=:
    echo "${versions[*]:-}"
  }
  IFS="$OLDIFS"

  if [[ -n $any_not_installed ]]; then
    exit 1
  fi
}
