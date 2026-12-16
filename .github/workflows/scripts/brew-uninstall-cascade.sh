#!/bin/bash

set -eo pipefail
export PS4='+(${BASH_SOURCE}:${LINENO}): ${FUNCNAME[0]:+${FUNCNAME[0]}(): }'
set -x

declare -a packages rdepends
packages=("$@")

# Have to try one by one, otherwise `brew uses` would only print
#  packages that require them all rather than any of them.
# With --recursive or --include-*, brew uses info from formula rather than install receipt,
#  possibly giving incorrect info if the installation is outdated.
OLDIFS="$IFS"
brew_uses() {
  package="${1:?}"
  local -a direct_rdepends
  direct_rdepends=($(brew uses --installed "$package") $(brew uses --installed --include-build --include-test "$package"))
  for rdep in "${direct_rdepends[@]}"; do
    if { IFS=:; [[ ":${rdepends[*]}:" != *:"$rdep":* ]]; }; then
      IFS="$OLDIFS"
      rdepends+=($rdep)
      brew_uses "$rdep"
    else
      IFS="$OLDIFS"
    fi

  done
}

for package in "${packages[@]}"; do
  brew_uses "$package"
done
HOMEBREW_NO_AUTOREMOVE=1 brew uninstall "${packages[@]}" "${rdepends[@]}"
