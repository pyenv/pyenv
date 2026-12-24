#!/usr/bin/env bash
set -euo pipefail

released=$(gh release view --json tagName --jq .tagName)
[[ $released =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 0
tag="${released%.*}.$((${released##*.} + 1))"
bot='262257361+pyenv-bot[bot]@users.noreply.github.com'

# A rerun checks out the original commit, which may be one commit behind our tag.
tagger=$(git tag -l "$tag" --format='%(taggeremail:trim)')
if [[ $tagger != "$bot" ]]; then
  # Leave manual tags and prereleases alone.
  [[ $(git describe --first-parent --tags --abbrev=0) == "$released" ]] || exit 0
  changes=$(git diff --name-only --no-renames --diff-filter=AM "$released" HEAD -- plugins/python-build/share/python-build)
  [[ -n $changes ]] || exit 0

  notes="$RUNNER_TEMP/notes.md"
  gh api 'repos/{owner}/{repo}/releases/generate-notes' --jq .body \
    -f tag_name="$tag" -f previous_tag_name="$released" -f target_commitish="$GITHUB_SHA" | tr -d '\r' > "$notes"

  # Keep only the list of changes in the changelog.
  {
    head -n 2 CHANGELOG.md
    echo "## Release $tag"
    sed '1d; /^$/q' "$notes"
    tail -n +3 CHANGELOG.md
  } > "$RUNNER_TEMP/changelog"
  mv "$RUNNER_TEMP/changelog" CHANGELOG.md

  version=${tag#v}
  sed -i "s/^version=.*/version=\"$version\"/" libexec/pyenv---version
  sed -i "s/^PYTHON_BUILD_VERSION=.*/PYTHON_BUILD_VERSION=\"$version\"/" plugins/python-build/bin/python-build
  git config user.name 'pyenv-bot[bot]'
  git config user.email "$bot"
  git commit -m "$version" -- CHANGELOG.md libexec/pyenv---version plugins/python-build/bin/python-build
  git tag -a "$tag" --cleanup=verbatim -F "$notes"
  git push --atomic origin HEAD:refs/heads/master "refs/tags/$tag"
fi

# A retry after a successful push can publish directly from the annotated tag.
gh release create "$tag" --verify-tag --title "$tag" --notes-from-tag
