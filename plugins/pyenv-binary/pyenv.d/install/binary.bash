# Nested installs should use the original hook path
PYENV_HOOK_PATH="${PYENV_HOOK_PATH#*:}"

use_binary_prefix() {
  PREFIX="$PYENV_ROOT/binaries/$VERSION_NAME"
  mkdir "$PREFIX"
  # pyenv-install doesn't clean up if another before_install hook fails
  trap 'rmdir "$PREFIX" 2>/dev/null || true' EXIT
  PREFIX="$(cd "$PREFIX" && pwd -P)"
}

link_binary_version() {
  if [ "$STATUS" -eq 0 ]; then
    pyenv-link-version --quiet "$PREFIX" "$VERSION_ALIAS" || { cleanup; exit 1; }
  fi
}

before_install use_binary_prefix
after_install link_binary_version
