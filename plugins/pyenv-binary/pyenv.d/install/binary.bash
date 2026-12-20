# Nested installs should use the original hook path
PYENV_HOOK_PATH="${PYENV_HOOK_PATH#*:}"

use_binary_prefix() {
  binary_prefix="$PYENV_ROOT/binaries/$VERSION_NAME"
  mkdir "$binary_prefix"
  trap 'PREFIX="$binary_prefix" cleanup' SIGINT
  # pyenv-install doesn't clean up if another before_install hook fails
  trap 'rmdir "$binary_prefix" 2>/dev/null || true' EXIT
  PREFIX="$(cd "$binary_prefix" && pwd -P)"
}

link_binary_version() {
  if [ "$STATUS" -ne 0 ]; then
    PREFIX="$binary_prefix"
  elif ! pyenv-link-version --quiet "$PREFIX" "$VERSION_ALIAS"; then
    PREFIX="$binary_prefix" cleanup
    exit 1
  fi
}

before_install use_binary_prefix
after_install link_binary_version
