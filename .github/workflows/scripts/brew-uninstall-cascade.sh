#!/bin/bash

export PS4='+(${BASH_SOURCE}:${LINENO}): ${FUNCNAME[0]:+${FUNCNAME[0]}(): }'
set -x

declare -a packages rdepends
echo "$@"
packages=("$@")

# have to try one by one, otherwise `brew uses` would only print
# packages that require them all rather than any of them
for package in "${packages[@]}"; do
  addition="$(brew uses --installed --recursive "$package")"
  echo $addition
  rdepends+=($addition)
done
brew uninstall "${packages[@]}" "${rdepends[@]}"
