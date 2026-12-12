# The `pyenv version-file' subcommand. See lib/pyenv.bash.

# Set _pyenv_result to what `pyenv version-file [<dir>]' prints and return its
# exit status.
_pyenv_version_file() {
  local target_dir="${1:-}" dir

  _pyenv_find_local_version_file() {
    local root="${1:?}"
    # Nonexistent paths are UB as of this writing.
    # Relative ones cause a failure but absolute ones don't
    if [[ $root != /* ]]; then
      root=$(CDPATH= cd -- "$root" && pwd) || return
    fi
    # Original Rbenv code supports UNC notation for Cygwin/MinGW
    # (https://github.com/rbenv/rbenv/pull/529)
    # POSIX.1-2024 still allows to treat //<name> in implementation-specific manner
    # (https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap04.html#tag_04_16)
    # even though few UNIX variants do that
    local unc=; [[ $root =~ ^//[^/] && ! / -ef // ]] && unc=1
    root="${root%/}"
    # when testing root, $root is ""
    while true; do
      # don't test //.python-version if // is special
      # as it's pointless and possibly very slow
      # if it e.g. leads to a network search
      [[ "${unc:-}" && $root == / ]] && break

      if [[ -f $root/.python-version ]]; then
        _pyenv_result="$root/.python-version"
        return 0
      fi
      [[ -n $root ]] || break
      root="${root%/*}"
    done
    return 1
  }

  if [ -n "$target_dir" ]; then
    _pyenv_find_local_version_file "$target_dir"
  else
    # In tests, PYENV_DIR is not set, ultimately leading to "cd: null directory" in OpenSUSE
    # While most `cd` implementations treat an empty argument the same as missing, that's still wrong
    dir="${PYENV_DIR:-$PWD}"
    _pyenv_find_local_version_file "$dir" || {
      [ "$dir" != "$PWD" ] && _pyenv_find_local_version_file "$PWD"
    } || _pyenv_result="${PYENV_ROOT:-}/version"
  fi
}

_pyenv_cmd_version_file() {
  local _pyenv_result
  _pyenv_version_file "$@" || exit
  echo "$_pyenv_result"
}
