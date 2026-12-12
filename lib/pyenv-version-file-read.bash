# The `pyenv version-file-read' subcommand. See lib/pyenv.bash.

# Set _pyenv_result to what `pyenv version-file-read <file>' prints (without
# the newline) and return its exit status.
_pyenv_version_file_read() {
  local VERSION_FILE="${1:-}" IFS=$' \t\n\r' version sep=

  _pyenv_is_version_safe() {
    # As needed, check that the constructed path exists as a child path of PYENV_ROOT/versions
    local version="$1"
    if [[ "$version" == ".." || "$version" == */* ]]; then
      # Sanity check the value of version to prevent malicious path-traversal
      (
        cd "$PYENV_ROOT/versions/$version" &>/dev/null || exit 1
        [[ "$PWD" == "$PYENV_ROOT/versions/"* ]]
      )
      return $?
    else
      return 0
    fi
  }

  _pyenv_result=
  if [ -s "$VERSION_FILE" ]; then
    # Read the first non-whitespace word from the specified version file.
    # Be careful not to load it whole in case there's something crazy in it.
    # `read` always assigns the vars, even when it fails
    while read -n 1024 -r version _ || [[ $version ]]; do
      if [[ -z "$version" || "$version" == \#* ]]; then
        # Skip empty lines and comments
        continue
      elif ! _pyenv_is_version_safe "$version"; then
        # CVE-2022-35861 allowed arbitrary code execution in some contexts and is mitigated by is_version_safe.
        echo "pyenv: invalid version \`$version' ignored in \`$VERSION_FILE'" >&2
        continue
      fi
      _pyenv_result="$_pyenv_result$sep$version"
      sep=:
    done <"$VERSION_FILE"
    [[ $sep ]] && return 0
  fi

  return 1
}

_pyenv_cmd_version_file_read() {
  local _pyenv_result
  _pyenv_version_file_read "$@" || exit
  echo "$_pyenv_result"
}
