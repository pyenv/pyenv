Creating a release
==================

The release of the new version of Pyenv is done via GitHub Releases.

Release checklist:
* Start [drafting a new release on GitHub](https://github.com/pyenv/pyenv/releases) to generate a summary of changes.  
Type the would-be tag name in the "Choose a tag" field and press "Generate release notes"
  * The summary may need editing. E.g. rephrase entries, delete/merge entries that are too minor or irrelevant to the users (e.g. typo fixes, CI)
* Add a sponsors section to the release notes by running:
  ```bash
  .github/scripts/generate_release_notes_sponsors.py
  ```
  Paste the output at the end of the release notes.
  * This lists new GitHub Sponsors and OpenCollective backers since the last release or within the last month, whichever is longer.
  * The GitHub Sponsors query requires the `gh` CLI with the `read:user` scope.
  * If OpenCollective is unavailable, pass `--skip-opencollective` and add those backers manually.
* Update `CHANGELOG.md` with the new version number and the edited summary (only the changes section)
* Push the version number in `libexec/pyenv---version` and `plugins/python-build/bin/python-build`
  * Minor version is pushed if there are significant functional changes (not e.g. bugfixes/formula adaptations/supporting niche use cases).
  * Major version is pushed if there are breaking changes
* Commit the changes locally into `master`
* Create a new tag locally with the same name as specified in the new release window
* Push the changes including the tag
* In the still open new release window, press "Publish release". The now-existing tag will be used.


Carrying over changes from rbenv and ruby-build
===============================================

Pyenv is a fork of [rbenv](https://github.com/rbenv/rbenv), and `plugins/python-build` of [ruby-build](https://github.com/rbenv/ruby-build).
They have diverged too much to merge them, so useful changes are carried over one commit at a time.

Commits checked so far (update this after checking newer ones):
* rbenv: up to `305403b9` (2026-12-08)
* ruby-build: up to `45194863` (2026-12-27)

How to do this:
* Add both repositories. `--no-tags` is there because their release tags would get mixed up with ours.
  ```bash
  git remote add --no-tags rbenv https://github.com/rbenv/rbenv.git
  git remote add --no-tags ruby-build https://github.com/rbenv/ruby-build.git
  git fetch --multiple rbenv ruby-build
  ```
* Look through the commits since the last check:
  ```bash
  git log -p --reverse --no-merges 305403b9..rbenv/master -- libexec completions rbenv.d test
  git log -p --reverse --no-merges 45194863..ruby-build/master -- bin test
  ```
* Define this function in Bash. It applies a commit to the current branch with everything renamed, and keeps its author and message.
  ```bash
  carry_over() {
    local repo="$1" commit="$2" dir= paths=(libexec completions rbenv.d test)
    [[ $repo == ruby-build ]] && dir=plugins/python-build paths=(bin test)
    git format-patch -1 --stdout "$commit" -- "${paths[@]}" |
      sed -e '1,/^---$/!{s/rbenv/pyenv/g; s/RBENV/PYENV/g; s/ruby/python/g; s/RUBY/PYTHON/g; s/Ruby/Python/g;}' \
          -e '1,/^---$/s,\([ (]\)#\([0-9]\),\1rbenv/'"$repo"'#\2,g' |
      git am -C1 --reject ${dir:+--directory="$dir"}
  }
  ```
  * In the message, it only adds the repository to issue numbers. Otherwise, `Fixes #123` would close our issue.
* Use it for each useful commit:
  ```bash
  carry_over rbenv <commit>
  carry_over ruby-build <commit>
  ```
  * If some parts don't fit, they are saved in `*.rej` files. Make these changes by hand, delete the files (`git clean -f '*.rej'`), `git add` the result and run `git am --continue`.
  * To skip such a commit instead, run `git am --abort`, `git checkout .` and `git clean -f '*.rej'`, and delete the files it added (see `git status`). This also discards your uncommitted changes, so commit or stash them first.
* Check the result, especially:
  * Links: they are renamed, too
  * Variables that can be unset: most scripts in `libexec` use `set -u` here but not in rbenv, so they need `${VAR:-}`

To offer a change of ours to them, do the same in a clone of their repository, with the names swapped. For `python-build`, `git format-patch` also needs `--relative=plugins/python-build`.

What not to carry over:
* Version bumps and the definitions in `share/ruby-build`
* Anything specific to Ruby, e.g. RubyGems and Bundler (`GEM_HOME`, `rbenv.d/exec/gem-rehash`), JRuby, TruffleRuby, YJIT, libyaml, which OpenSSL to use
* Logic that expects a single version. Here, several can be selected at once, e.g. `PYENV_VERSION=3.13:3.12`.
* `rbenv init` editing the startup files by default. Here, this is `pyenv init --install`.
* `build_package_ldflags_dirs` from older versions of `ruby-build`. It creates the directories from `LDFLAGS` for a check that only Ruby has, and this made installations without root fail ([#732](https://github.com/pyenv/pyenv/issues/732)).
