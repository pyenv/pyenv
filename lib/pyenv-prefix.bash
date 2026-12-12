# The `pyenv prefix' subcommand. See lib/pyenv.bash.

_pyenv_cmd_prefix() {
  # Provide pyenv completions
  if [ "${1:-}" = "--complete" ]; then
    echo system
    _pyenv_exec versions --bare
  fi

  if [ -n "${1:-}" ]; then
    OLDIFS="$IFS"
    { IFS=:
      export PYENV_VERSION="$*"
    }
    IFS="$OLDIFS"
  elif [ -z "${PYENV_VERSION:-}" ]; then
    PYENV_VERSION="$(_pyenv_exec version-name)"
  fi

  PYENV_PREFIX_PATHS=()
  OLDIFS="$IFS"
  { IFS=:
    # Unquoted $VAR does glob expansion (against the current dir's contents) after IFS-splitting
    # which is undesired
    set -f
    for version in ${PYENV_VERSION:-}; do
      if [ "$version" = "system" ]; then
        for python_name in python python3 python2; do
          PYENV_VERSION="${version}" _pyenv_capture PYTHON_PATH which "$python_name" --skip-advice 2>/dev/null
          [ "$_pyenv_status" -ne 0 ] || break
        done
        if [ "$_pyenv_status" -eq 0 ]; then
          shopt -s extglob
          # In some distros (Arch), Python can be found in sbin as well as bin
          PYENV_PREFIX_PATH="${PYTHON_PATH%/?(s)bin/*}"
          PYENV_PREFIX_PATH="${PYENV_PREFIX_PATH:-/}"
        else
          echo "pyenv: system version not found in PATH" >&2
          exit 1
        fi
      else
        version="$(_pyenv_exec latest -f "$version")"
        PYENV_PREFIX_PATH="${PYENV_ROOT}/versions/${version}"
      fi
      if [ -d "$PYENV_PREFIX_PATH" ]; then
        PYENV_PREFIX_PATHS+=("$PYENV_PREFIX_PATH")
      else
        echo "pyenv: version \`${version}' not installed" >&2
        exit 1
      fi
    done
    set +f
  }
  IFS="$OLDIFS"

  OLDIFS="$IFS"
  { IFS=:
    echo "${PYENV_PREFIX_PATHS[*]-}"
  }
  IFS="$OLDIFS"
}
