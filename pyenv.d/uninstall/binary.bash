# Unlike readlink, resolves a relative target from the link's directory
link_target() {
  local target
  target="$(readlink "$1")"
  [[ $target == /* ]] || target="${1%/*}/$target"
  echo "$target"
}

find_binary_package() {
  local package path link env
  [[ -L "$PREFIX" && -d "$PREFIX" ]] || return 0
  package="$(cd "$PREFIX" && pwd -P)"
  [[ "${package%/*}" -ef "$PYENV_ROOT/binaries" ]] || return 0

  for path in "$PYENV_ROOT"/versions/{*,.*}; do
    [[ "$path" != "$PREFIX" && "$path" -ef "$package" ]] || continue
    # An alias only keeps the package through the version it points to
    link="$path"
    while [[ -L "$link" ]]; do
      link="$(link_target "$link")"
      [[ "$(dirname "$link")" -ef "$PYENV_ROOT/versions" ]] && continue 2
    done
    # A virtualenv's short name can point through the link being removed
    for env in "$PREFIX"/envs/*; do
      [ -d "$env" ] || continue
      if [ "$(readlink "$PYENV_ROOT/versions/${env##*/}" 2>/dev/null)" = "$env" ]; then
        echo "pyenv-binary: remove virtualenv \`${env##*/}' or the other version links first" >&2
        exit 1
      fi
    done
    return 0
  done

  # Let pyenv-virtualenv see the directory being removed
  PREFIX="$package"
}

remove_binary_link() {
  local link="$PYENV_ROOT/versions/$VERSION_NAME"
  # The link may also be left from an uninstall that failed to rehash
  if [[ -L "$link" && ! -e "$link" && "$(dirname "$(link_target "$link")")" -ef "$PYENV_ROOT/binaries" ]]; then
    rm "$link"
  fi
}

before_uninstall find_binary_package
after_uninstall remove_binary_link
