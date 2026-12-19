# The `pyenv which' subcommand. See lib/pyenv.bash.

_pyenv_cmd_which() {
  # Provide pyenv completions
  if [ "${1:-}" = "--complete" ]; then
    _pyenv_exec shims --short
  fi

  system="system"
  SKIP_ADVICE=
  PYENV_COMMAND="${1:-}"

  while [[ $# -gt 0 ]]
  do
    case "$1" in
      --skip-advice)
        SKIP_ADVICE=1
        shift
        ;;
      --nosystem)
        system=
        shift
        ;;
      *)
        shift
        ;;
    esac
  done


  _pyenv_remove_from_path() {
    local -a paths_to_remove
    IFS=: read -r -a paths_to_remove <<< "$1"
    local path_to_remove path_before
    local result=":${PATH//\~/${HOME:-}}:"
    for path_to_remove in "${paths_to_remove[@]}"; do
      while true; do
        path_before="$result"
        result="${result//:$path_to_remove:/:}"
        if [[ ${#path_before} == "${#result}" ]]; then break; fi
      done
    done
    result="${result:1:${#result}-2}"
    echo "$result"
  }

  if [ -z "$PYENV_COMMAND" ]; then
    _pyenv_run help --usage which >&2
    exit 1
  fi

  OLDIFS="$IFS"
  # Unquoted $VAR or VAR=() of unquoted value does glob expansion (against the current dir's contents)
  # after IFS-splitting which is undesired
  set -f
  IFS=: versions=(${PYENV_VERSION:-${_PYENV_CACHED_VERSION_NAME:-$(_pyenv_exec version-name -f)}})
  set +f
  IFS="$OLDIFS"
  unset _PYENV_CACHED_VERSION_NAME

  nonexistent_versions=()
  PYENV_COMMAND_PATH=

  for version in ${versions[@]+"${versions[@]}"} "$system"; do
    version_path=
    if [ "$version" = "system" ]; then
      PROGRAM="$(echo "$PYENV_COMMAND" | tr a-z- A-Z_ | sed 's/[^A-Z0-9_]/_/g')"
      NR_CUSTOM_SHIM_PATHS="_PYENV_SHIM_PATHS_$PROGRAM"
      custom_shims=
      if [ -n "${!NR_CUSTOM_SHIM_PATHS:-}" ]; then
        custom_shims=":${!NR_CUSTOM_SHIM_PATHS}"
      fi
      SEARCH_PATH="$(_pyenv_remove_from_path "${PYENV_ROOT}/shims${custom_shims}")"
      PYENV_COMMAND_PATH="$(PATH="$SEARCH_PATH" command -v "$PYENV_COMMAND" || true)"
    else
      if [[ -n $version && -d ${PYENV_ROOT}/versions/${version} ]]; then
        # An installed version: this is what pyenv-prefix would print
        version_path="${PYENV_ROOT}/versions/${version}"
      else
        # $version may be a prefix to be resolved by pyenv-latest
        _pyenv_capture version_path prefix "${version}" 2>/dev/null
        if [ "$_pyenv_status" -ne 0 ]; then
          nonexistent_versions+=("$version")
          continue
        fi
      fi
      PYENV_COMMAND_PATH="$version_path/bin/${PYENV_COMMAND}"
    fi
    if [[ -x "$PYENV_COMMAND_PATH" && -f "$PYENV_COMMAND_PATH" ]]; then
      break
    fi
  done

  _pyenv_get_hooks which
  scripts=("${_pyenv_hooks[@]+"${_pyenv_hooks[@]}"}")

  # Resolve $version for hooks
  # If the search failed, it may not make much sense (it's the last version tried)
  # but hook may expect it anyway.
  # XXX: pass '' if the search failed?
  if [[ -n ${scripts[0]:-} && -n $version_path ]]; then
    version="$(basename "$version_path")"
  fi
  unset version_path

  # bash < 4.4 (incl. macOS's 3.2) treats an empty array as unbound under set -u,
  # and hooks are third-party code, so relax nounset while sourcing them
  set +u
  for script in "${scripts[@]}"; do
    source "$script"
  done
  set -u

  if [[ -x "$PYENV_COMMAND_PATH" && -f "$PYENV_COMMAND_PATH" ]]; then
    echo "$PYENV_COMMAND_PATH"
  else
    if [ "${#nonexistent_versions[@]}" -gt 0 ]; then
      for version in "${nonexistent_versions[@]}"; do
        echo "pyenv: version \`$version' is not installed (set by $(_pyenv_exec version-origin))" >&2
      done
    fi

    echo "pyenv: $PYENV_COMMAND: command not found" >&2
    if [ -z "$SKIP_ADVICE" ]; then
      _pyenv_capture versions whence "$PYENV_COMMAND"
      if [ -n "$versions" ]; then
        { echo
          echo "The \`$PYENV_COMMAND' command exists in these Python versions:"
          echo "$versions" | sed 's/^/  /g'
          echo
          echo "Note: See 'pyenv help global' for tips on allowing multiple"
          echo "      Python versions to be found at the same time."
        } >&2
      fi
    fi

    exit 127
  fi
}
