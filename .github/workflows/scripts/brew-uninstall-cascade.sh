#!/bin/bash

set -eo pipefail
export PS4='+(${BASH_SOURCE}:${LINENO}): ${FUNCNAME[0]:+${FUNCNAME[0]}(): }'
set -x

declare -a packages rdepends
packages=("$@")

# have to try one by one, otherwise `brew uses` would only print
# packages that require them all rather than any of them.
# with --recursive, brew uses info from formula rather than install receipt,
# possibly giving incorrect info if the installation is outdated
# so we have to recurse ourselves
brew_uses() {
  package="${1:?}"
  local -a rdepends=($(brew uses --installed --include-build "$package"))
  for rdep in "${rdepends[@]}"; do
    rdepends+=($(brew_uses "$rdep"))
  done
  echo "${rdepends[@]}"
}

for package in "${packages[@]}"; do
  rdepends+=($(brew_uses "$package"})
done
brew uninstall "${packages[@]}" "${rdepends[@]}"
