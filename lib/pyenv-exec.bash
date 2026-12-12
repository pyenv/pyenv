# The `pyenv exec' subcommand. See lib/pyenv.bash.

_pyenv_cmd_exec() {
  # Provide pyenv completions
  if [ "${1:-}" = "--complete" ]; then
    echo --environment
    _pyenv_exec shims --short
  fi

  MODIFY_ENV=
  if [ "${1:-}" = "-N" ] || [ "${1:-}" = "--environment" ]; then
    MODIFY_ENV=true
    shift
  fi

  PYENV_VERSION="$(_pyenv_exec version-name -f)"
  PYENV_COMMAND="${1:-}"

  if [ -z "$PYENV_COMMAND" ]; then
    _pyenv_run help --usage exec >&2
    exit 1
  fi

  if [[ -n ${_PYENV_SHIM_PATH:-} ]]; then
    PROGRAM="$(echo "$PYENV_COMMAND" | tr a-z- A-Z_ | sed 's/[^A-Z0-9_]/_/g')"
    NR_PYENV_SHIM_PATHS_PROGRAM="_PYENV_SHIM_PATHS_${PROGRAM}"
    export -- "$NR_PYENV_SHIM_PATHS_PROGRAM=$_PYENV_SHIM_PATH${!NR_PYENV_SHIM_PATHS_PROGRAM:+:${!NR_PYENV_SHIM_PATHS_PROGRAM}}"
    unset PROGRAM NR_PYENV_SHIM_PATHS_PROGRAM
    unset _PYENV_SHIM_PATH
  fi

  PYENV_COMMAND_PATH="$(_PYENV_CACHED_VERSION_NAME="$PYENV_VERSION" _pyenv_exec which "$PYENV_COMMAND")"
  PYENV_BIN_PATH="${PYENV_COMMAND_PATH%/*}"

  export PYENV_VERSION

  _pyenv_get_hooks exec
  scripts=("${_pyenv_hooks[@]+"${_pyenv_hooks[@]}"}")
  # bash < 4.4 (incl. macOS's 3.2) treats an empty array as unbound under set -u,
  # and hooks are third-party code, so relax nounset while sourcing them
  set +u
  for script in "${scripts[@]}"; do
    source "$script"
  done
  set -u

  shift 1
  if [ "${PYENV_BIN_PATH#${PYENV_ROOT}}" != "${PYENV_BIN_PATH}" ]; then
    # Only add to $PATH for non-system version.
    export PATH="${PYENV_BIN_PATH}:${PATH}"
  fi
  if [ -n "$MODIFY_ENV" ]; then
    # Check if multiple Python versions are selected
    VERSIONS=$(_pyenv_exec prefix)
    if [[ "$VERSIONS" == *:* ]]; then
      VERSION="${VERSIONS%%:*}"
      echo "pyenv: Warning: multiple Python versions are selected." \
      "Setting environment variables for the first one, (${VERSION#$PYENV_ROOT})" >&2
    else
      VERSION="$VERSIONS"
    fi

    # Assign the correct version of PYTHONHOME
    export PYTHONHOME="$VERSION"
    case "$(uname -s)" in
      Darwin)
        export DYLD_LIBRARY_PATH="${PYTHONHOME}/lib${DYLD_LIBRARY_PATH:+:${DYLD_LIBRARY_PATH}}"
        ;;
      *)
        export LD_LIBRARY_PATH="${PYTHONHOME}/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
        ;;
    esac
  fi
  exec "$PYENV_COMMAND_PATH" "$@"
}
