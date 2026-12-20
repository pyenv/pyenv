# Nested installs should use the original hook path
PYENV_HOOK_PATH="${PYENV_HOOK_PATH#*:}"

use_binary_prefix() {
  local binary_prefix="$PYENV_ROOT/binaries/$VERSION_NAME"
  mkdir "$binary_prefix"
  CLEANUP_PREFIX="$binary_prefix"
  # pyenv-install doesn't clean up if another before_install hook fails
  trap 'rmdir "$CLEANUP_PREFIX" 2>/dev/null || true' EXIT
  PREFIX="$(cd "$binary_prefix" && pwd -P)"
}

link_binary_version() {
  if [ "$STATUS" -eq 0 ] && ! pyenv-link-version --quiet "$PREFIX" "$VERSION_ALIAS"; then
    cleanup
    exit 1
  fi
}

before_install use_binary_prefix
after_install link_binary_version
