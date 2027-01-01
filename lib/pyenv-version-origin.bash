# The `pyenv version-origin' subcommand. See lib/pyenv.bash.

_pyenv_cmd_version_origin() {
  PYENV_VERSION_ORIGIN=

  _pyenv_get_hooks version-origin
  scripts=("${_pyenv_hooks[@]+"${_pyenv_hooks[@]}"}")
  # bash < 4.4 (incl. macOS's 3.2) treats an empty array as unbound under set -u,
  # and hooks are third-party code, so relax nounset while sourcing them
  set +u
  for script in "${scripts[@]}"; do
    source "$script"
  done
  set -u

  if [[ -n ${PYENV_VERSION_ORIGIN:-} ]]; then
    echo "$PYENV_VERSION_ORIGIN"
  elif [[ -n ${PYENV_VERSION:-} ]]; then
    echo "PYENV_VERSION environment variable"
  else
    _pyenv_exec version-file
  fi
}
