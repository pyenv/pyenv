#!/bin/bash

set -eo pipefail

declare -a packages rdepends
packages=("$@")

# Get everything in one call since each `brew uses` takes seconds.
# Dependencies from the install receipts are needed, too: an outdated installation
#  may have different ones than the current formula.
# Looks like the same issue as https://github.com/Homebrew/brew/issues/16032 .
# `brew deps --installed` cannot be used: it omits outdated dependencies.
rdepends=($(brew info --json=v2 --installed | jq -r '
  [
    (.formulae[] | {
      name: .full_name,
      deps: [
        .installed[].runtime_dependencies[]?.full_name,
        (.dependencies, .recommended_dependencies, .build_dependencies, .test_dependencies)[]
      ]
    }),
    (.casks[] | {name: .full_token, deps: [.depends_on.formula[]?]})
  ] as $installed
  | def add_rdepends:
      . as $found
      | (. + [$installed[] | select(any(.deps[]; IN($found[]))).name] | unique)
      | if length > ($found | length) then add_rdepends else . end;
  ($ARGS.positional | unique | add_rdepends) - $ARGS.positional
  | .[]' --args "${packages[@]}"))
HOMEBREW_NO_AUTOREMOVE=1 brew uninstall "${packages[@]}" "${rdepends[@]}"
