# The `pyenv --version' subcommand. See lib/pyenv.bash.

_pyenv_cmd___version() {
  version="2.9.0"
  git_revision=

  # not using grep -q to avoid SIGPIPE which would fail the condition
  if cd "$_PYENV_LIB_LIBEXEC_DIR" 2>/dev/null && git remote -v 2>/dev/null | grep pyenv >/dev/null; then
    git_revision="$(git describe --tags HEAD 2>/dev/null || true)"
    git_revision="${git_revision#v}"
  fi

  echo "pyenv ${git_revision:-$version}"
}
