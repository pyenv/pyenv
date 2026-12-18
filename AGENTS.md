# Notes for AI coding agents

Read [CONTRIBUTING.md](CONTRIBUTING.md) and [test/README.md](test/README.md) before making changes. This file only covers a few things that are easy to miss.

## Testing

* Pyenv has to work in Bash 3.2, but `make test` only uses your local Bash, which is often newer. CI also tests with the Bash versions listed in the `Makefile` (in Docker) and whatever Bash comes with GitHub's Ubuntu and macOS images. If you have Docker, run `make test-docker` too.
* Run the full test suite before submitting a change. While working on it, you can run a single file with the target for its suite, e.g. `BATS_FILE_FILTER=rehash.bats make test-unit`. Don't set `BATS_FILE_FILTER` for `make test` or `make test-docker`, they fail at any suite that doesn't have that file.
* Before writing a new test helper, check `test/test_helper.bash` and the `test_helper.bash` of the suite you're working on.

## Commits and pull requests

* Write commit subjects like the recent ones for the same kind of change, e.g. `rehash: <summary>` or `Add CPython <version>`.
* Don't touch the CI workflows or the `Makefile` unless the change needs it.
