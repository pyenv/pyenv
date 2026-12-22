#!/usr/bin/env bats

load test_helper

@test "empty rehash" {
  assert [ ! -d "${PYENV_ROOT}/shims" ]
  run pyenv-rehash
  assert_success ""
  assert [ -d "${PYENV_ROOT}/shims" ]
  run ls "${PYENV_ROOT}/shims"
  assert_success ""
}

@test "non-writable shims directory" {
  mkdir -p "${PYENV_ROOT}/shims"
  chmod -w "${PYENV_ROOT}/shims"
  skip_if_nonposix_security -w "${PYENV_ROOT}/shims"

  run pyenv-rehash
  assert_failure "pyenv: cannot rehash: ${PYENV_ROOT}/shims isn't writable"
}

@test "rehash in progress" {
  export PYENV_REHASH_TIMEOUT=1
  mkdir -p "${PYENV_ROOT}/shims"
  touch "${PYENV_ROOT}/shims/.pyenv-shim"
  #avoid failure due to a localized error message
  LANG=C run pyenv-rehash
  assert_failure
  assert_output_glob <<!
pyenv: cannot rehash: couldn't acquire lock ${PYENV_ROOT}/shims/.pyenv-shim for 1 seconds. Last error message:
*/pyenv-rehash: line *: ${PYENV_ROOT}/shims/.pyenv-shim: cannot overwrite existing file
!
}

@test "wait until lock acquisition" {
  export PYENV_REHASH_TIMEOUT=5
  mkdir -p "${PYENV_ROOT}/shims"
  touch "${PYENV_ROOT}/shims/.pyenv-shim"
  bash -c "sleep 1 && rm -f ${PYENV_ROOT}/shims/.pyenv-shim" &
  run pyenv-rehash
  assert_success
}

@test "removes stale lockfile" {
  mkdir -p "${PYENV_ROOT}/shims"
  # A portable code to set mtime to "N minutes ago" is long and unwieldy,
  # see https://unix.stackexchange.com/questions/806015/portably-set-a-files-time-to-n-minutes-ago
  # Using a fixed timestamp far in the past is infinitely simpler and good enough for the test
  touch -t 200001010000.00 "${PYENV_ROOT}/shims/.pyenv-shim"
  run pyenv-rehash
  assert_success ""
  assert [ ! -e "${PYENV_ROOT}/shims/.pyenv-shim" ]
}

@test "creates shims" {
  create_alt_executable_in_version "2.7" "python"
  create_alt_executable_in_version "2.7" "fab"
  create_alt_executable_in_version "3.4" "python"
  create_alt_executable_in_version "3.4" "py.test"

  assert [ ! -e "${PYENV_ROOT}/shims/fab" ]
  assert [ ! -e "${PYENV_ROOT}/shims/python" ]
  assert [ ! -e "${PYENV_ROOT}/shims/py.test" ]

  run pyenv-rehash
  assert_success ""

  run ls "${PYENV_ROOT}/shims"
  assert_success
  assert_output <<OUT
fab
py.test
python
OUT
}

@test "preserves shims if executable discovery fails" {
  mkdir -p "${PYENV_ROOT}/shims"
  touch "${PYENV_ROOT}/shims/existing"
  create_stub pyenv-versions "exit 27"

  run pyenv-rehash

  assert_equal 27 "$status"
  [ -f "${PYENV_ROOT}/shims/existing" ]
  [ ! -e "${PYENV_ROOT}/shims/.pyenv-shim" ]
}

@test "removes stale shims" {
  mkdir -p "${PYENV_ROOT}/shims"
  touch "${PYENV_ROOT}/shims/oldshim1"
  chmod +x "${PYENV_ROOT}/shims/oldshim1"

  create_alt_executable_in_version "3.4" "fab"
  create_alt_executable_in_version "3.4" "python"

  run pyenv-rehash
  assert_success ""

  assert [ ! -e "${PYENV_ROOT}/shims/oldshim1" ]
}

@test "repairs an overwritten shim after the first shim" {
  create_alt_executable_in_version "3.4" "aaa"
  create_alt_executable_in_version "3.4" "python"
  pyenv-rehash
  printf '2\n' > "${PYENV_ROOT}/shims/python"

  run pyenv-rehash
  assert_success ""
  assert cmp "${PYENV_ROOT}/shims/aaa" "${PYENV_ROOT}/shims/python"

  PYENV_VERSION=3.4 run "${PYENV_ROOT}/shims/python"
  assert_success
}

@test "repairs truncated shim contents and preserves trailing newlines" {
  create_alt_executable_in_version "3.4" "aaa"
  create_alt_executable_in_version "3.4" "python"
  pyenv-rehash

  for contents in empty newline nul; do
    case "$contents" in
      empty) : > "${PYENV_ROOT}/shims/python" ;;
      newline) printf '\n' >> "${PYENV_ROOT}/shims/python" ;;
      nul) printf '\0' >> "${PYENV_ROOT}/shims/python" ;;
    esac
    run pyenv-rehash
    assert_success ""
    assert cmp "${PYENV_ROOT}/shims/aaa" "${PYENV_ROOT}/shims/python"
  done
}

@test "leaves valid shims unchanged when repairing another shim" {
  create_alt_executable_in_version "3.4" "aaa"
  create_alt_executable_in_version "3.4" "python"
  pyenv-rehash
  touch -t 200001010000.00 "${PYENV_ROOT}/shims/aaa"
  touch -t 200101010000.00 "${PYENV_TEST_DIR}/newer"
  printf '2\n' > "${PYENV_ROOT}/shims/python"

  run pyenv-rehash
  assert_success ""
  assert [ "${PYENV_ROOT}/shims/aaa" -ot "${PYENV_TEST_DIR}/newer" ]
  assert cmp "${PYENV_ROOT}/shims/aaa" "${PYENV_ROOT}/shims/python"
}

@test "repairs an unreadable shim without additional output" {
  create_alt_executable_in_version "3.4" "aaa"
  create_alt_executable_in_version "3.4" "python"
  pyenv-rehash
  chmod -r "${PYENV_ROOT}/shims/python"
  skip_if_nonposix_security -r "${PYENV_ROOT}/shims/python"

  run pyenv-rehash
  assert_success ""
  assert cmp "${PYENV_ROOT}/shims/aaa" "${PYENV_ROOT}/shims/python"
}

@test "does not read registered directories as shims" {
  create_alt_executable_in_version "3.4" "aaa"
  create_alt_executable_in_version "3.4" "python"
  pyenv-rehash
  rm "${PYENV_ROOT}/shims/python"
  mkdir "${PYENV_ROOT}/shims/python"

  run pyenv-rehash
  assert_success ""
  assert [ -d "${PYENV_ROOT}/shims/python" ]
}

@test "leaves valid shims unchanged with a multibyte root path" {
  [[ $(LC_ALL=en_US.UTF-8 locale charmap 2>/dev/null) == UTF-8 ]] || skip "-- UTF-8 locale not installed"
  export LC_ALL=en_US.UTF-8
  export PYENV_ROOT="${PYENV_ROOT}/pyenv 路径"
  create_alt_executable_in_version "3.4" "python"
  pyenv-rehash
  touch -t 200001010000.00 "${PYENV_ROOT}/shims/python"
  touch -t 200101010000.00 "${PYENV_TEST_DIR}/newer"

  run pyenv-rehash
  assert_success ""
  assert [ "${PYENV_ROOT}/shims/python" -ot "${PYENV_TEST_DIR}/newer" ]
}

@test "repairs explicitly registered hidden shims and preserves other dotfiles" {
  create_hook rehash hidden.bash <<'SH'
register_shim .foo
register_shim python
SH
  pyenv-rehash
  printf 'keep\n' > "${PYENV_ROOT}/shims/.keep"
  printf '2\n' > "${PYENV_ROOT}/shims/.foo"

  run pyenv-rehash
  assert_success ""
  assert cmp "${PYENV_ROOT}/shims/python" "${PYENV_ROOT}/shims/.foo"
  run cat "${PYENV_ROOT}/shims/.keep"
  assert_success "keep"
  assert [ ! -e "${PYENV_ROOT}/shims/.pyenv-shim" ]
}

@test "replaces a dangling registered symlink without writing through it" {
  create_alt_executable_in_version "3.4" "aaa"
  create_alt_executable_in_version "3.4" "python"
  pyenv-rehash
  rm "${PYENV_ROOT}/shims/python"
  ln -s "${PYENV_TEST_DIR}/missing/python" "${PYENV_ROOT}/shims/python"

  run pyenv-rehash
  assert_success ""
  assert [ ! -L "${PYENV_ROOT}/shims/python" ]
  assert [ ! -e "${PYENV_TEST_DIR}/missing/python" ]
  assert cmp "${PYENV_ROOT}/shims/aaa" "${PYENV_ROOT}/shims/python"
}

@test "preserves sourceable shims from the built-in rehash hook" {
  export PYENV_HOOK_PATH="${_PYENV_INSTALL_PREFIX}/pyenv.d"
  export PYENV_VERSION=3.4
  create_alt_executable_in_version "3.4" "aaa"
  create_alt_executable_in_version "3.4" "activate" <<'SH'
export PYENV_ACTIVATED=yes
SH
  create_alt_executable_in_version "3.4" "activate.fish"
  create_alt_executable_in_version "3.4" "gettext.sh"

  pyenv-rehash
  run pyenv-rehash
  assert_success ""
  assert cmp "${PYENV_ROOT}/shims/activate" "${PYENV_ROOT}/shims/activate.fish"
  assert cmp "${PYENV_ROOT}/shims/activate" "${PYENV_ROOT}/shims/gettext.sh"

  run bash -c '. "$PYENV_ROOT/shims/activate"; echo "$PYENV_ACTIVATED"'
  assert_success "yes"
}

@test "does not overwrite hook customizations when a shim is registered again" {
  create_alt_executable_in_version "3.4" "python"
  create_hook rehash custom.bash <<'SH'
register_shim .foo
printf 'custom\n' > "$SHIM_PATH/.foo"
printf 'custom\n' > "$SHIM_PATH/python"
register_shim python
register_shim .foo
SH

  run pyenv-rehash
  assert_success ""
  run cat "${PYENV_ROOT}/shims/python"
  assert_success "custom"
  run cat "${PYENV_ROOT}/shims/.foo"
  assert_success "custom"
}

@test "repairs existing shims before rehash hooks invoke them" {
  create_alt_executable_in_version "3.4" "python" "echo works"
  pyenv-rehash
  printf '2\n' > "${PYENV_ROOT}/shims/python"
  create_hook rehash invoke.bash <<'SH'
PYENV_VERSION=3.4 "$SHIM_PATH/python"
SH

  run pyenv-rehash
  assert_success "works"
}

@test "binary install locations containing spaces" {
  create_alt_executable_in_version "dirname1 p247" "python"
  create_alt_executable_in_version "dirname2 preview1" "py.test"

  assert [ ! -e "${PYENV_ROOT}/shims/python" ]
  assert [ ! -e "${PYENV_ROOT}/shims/py.test" ]

  run pyenv-rehash
  assert_success ""

  run ls "${PYENV_ROOT}/shims"
  assert_success
  assert_output <<OUT
py.test
python
OUT
}

@test "preserves spaces, tabs and literal globs in executable names" {
  create_alt_executable_in_version "3.4" "one  two"
  create_alt_executable_in_version "3.4" $'three\tfour'
  create_alt_executable_in_version "3.4" "tool *"
  cd "$BATS_TEST_TMPDIR"
  touch "tool expanded"

  run pyenv-rehash
  assert_success ""
  assert [ -x "$PYENV_ROOT/shims/one  two" ]
  assert [ -x "$PYENV_ROOT/shims/"$'three\tfour' ]
  assert [ -x "$PYENV_ROOT/shims/tool *" ]
  assert [ ! -e "$PYENV_ROOT/shims/one" ]
  assert [ ! -e "$PYENV_ROOT/shims/two" ]
  assert [ ! -e "$PYENV_ROOT/shims/tool expanded" ]
}

@test "preserves newlines in executable names across rehashes" {
  local name=$'line\nbreak\n'
  create_alt_executable_in_version "3.4" "python"
  create_alt_executable_in_version "3.4" "$name"
  create_alt_executable_in_version "3.5" "$name"
  mkdir -p "$PYENV_ROOT/shims"
  touch "$PYENV_ROOT/shims/line" "$PYENV_ROOT/shims/break"

  run pyenv-rehash
  assert_success ""
  assert [ -x "$PYENV_ROOT/shims/$name" ]
  cmp "$PYENV_ROOT/shims/python" "$PYENV_ROOT/shims/$name"
  assert [ ! -e "$PYENV_ROOT/shims/line" ]
  assert [ ! -e "$PYENV_ROOT/shims/break" ]

  run pyenv-rehash
  assert_success ""
  assert [ -x "$PYENV_ROOT/shims/$name" ]
  cmp "$PYENV_ROOT/shims/python" "$PYENV_ROOT/shims/$name"
}

@test "matches whole shim names during cleanup with the conda hook" {
  export PYENV_HOOK_PATH="$_PYENV_INSTALL_PREFIX/pyenv.d"
  create_alt_executable_in_version "3.4" conda
  create_alt_executable_in_version "3.4" curl
  create_alt_executable_in_version "3.4" "curl helper"
  mkdir -p "$PYENV_ROOT/shims"
  touch "$PYENV_ROOT/shims/helper"

  run pyenv-rehash
  assert_success ""
  assert [ -x "$PYENV_ROOT/shims/curl helper" ]
  assert [ ! -e "$PYENV_ROOT/shims/curl" ]
  assert [ ! -e "$PYENV_ROOT/shims/helper" ]
}

@test "carries original IFS within hooks" {
  create_hook rehash hello.bash <<SH
hellos=(\$(printf "hello\\tugly world\\nagain"))
echo HELLO="\$(printf ":%s" "\${hellos[@]}")"
exit
SH

  IFS=$' \t\n' run pyenv-rehash
  assert_success
  assert_output "HELLO=:hello:ugly:world:again"
}

# Everything a rehash depends on gets an old timestamp
# because Bash 3.2 only compares whole seconds.
setup_finished_rehash() {
  mkdir -p "${PYENV_ROOT}/shims"
  create_alt_executable_in_version "3.4" "python"
  create_alt_executable_in_version "3.4/envs/venv" "python"
  create_hook rehash report.bash <<<'make_shims hooktool; echo rehashed'
  mkdir -p "${PYENV_HOOK_PATH}/rehash/report.d"
  echo foo > "${PYENV_HOOK_PATH}/rehash/report.d/default.list"
  find "$PYENV_ROOT" "$PYENV_HOOK_PATH" -exec touch -t 200001010000.00 {} +
  run pyenv-rehash
  assert_success "rehashed"
}

@test "--if-needed does nothing if nothing has changed" {
  setup_finished_rehash
  run pyenv-rehash --if-needed
  assert_success ""
  run pyenv-rehash
  assert_success "rehashed"
}

@test "--if-needed rehashes if there was no rehash before" {
  create_alt_executable_in_version "3.4" "python"
  run pyenv-rehash --if-needed
  assert_success ""
  assert [ -x "${PYENV_ROOT}/shims/python" ]
}

@test "--if-needed rehashes if an executable is added" {
  for version in 3.4 3.4/envs/venv .hidden; do
    create_alt_executable_in_version ".hidden" "python"
    setup_finished_rehash
    create_alt_executable_in_version "$version" "fab"
    run pyenv-rehash --if-needed
    assert_success "rehashed"
    assert [ -x "${PYENV_ROOT}/shims/fab" ]
    rm "${PYENV_ROOT}/versions/$version/bin/fab"
  done
}

@test "--if-needed rehashes if a version, a virtualenv or its bin is removed" {
  for path in versions/3.4{/envs/venv/bin,/envs/venv,/bin,} versions; do
    setup_finished_rehash
    rm -r "${PYENV_ROOT}/$path"
    run pyenv-rehash --if-needed
    assert_success "rehashed"
  done
  assert [ ! -e "${PYENV_ROOT}/shims/python" ]
}

@test "--if-needed rehashes if a shim is overwritten or removed" {
  setup_finished_rehash
  echo overwritten > "${PYENV_ROOT}/shims/python"
  touch -t 203001010000.00 "${PYENV_ROOT}/shims/python"
  run pyenv-rehash --if-needed
  assert_success "rehashed"
  run grep overwritten "${PYENV_ROOT}/shims/python"
  assert_failure ""

  setup_finished_rehash
  rm "${PYENV_ROOT}/shims/python"
  touch -t 203001010000.00 "${PYENV_ROOT}/shims"
  run pyenv-rehash --if-needed
  assert_success "rehashed"
  assert [ -x "${PYENV_ROOT}/shims/python" ]
}

@test "--if-needed rehashes if hooks have changed" {
  setup_finished_rehash
  echo 'echo edited' > "${PYENV_HOOK_PATH}/rehash/report.bash"
  run pyenv-rehash --if-needed
  assert_success "edited"

  setup_finished_rehash
  echo bar > "${PYENV_HOOK_PATH}/rehash/report.d/default.list"
  run pyenv-rehash --if-needed
  assert_success "rehashed"

  create_hook rehash another.bash
  setup_finished_rehash
  rm "${PYENV_HOOK_PATH}/rehash/another.bash"
  run pyenv-rehash --if-needed
  assert_success "rehashed"

  setup_finished_rehash
  rm -r "${PYENV_HOOK_PATH}/rehash"
  run pyenv-rehash --if-needed
  assert_success ""
  assert [ ! -e "${PYENV_ROOT}/shims/hooktool" ]

  setup_finished_rehash
  export PYENV_HOOK_PATH="${PYENV_HOOK_PATH}:/nonexistent"
  run pyenv-rehash --if-needed
  assert_success "rehashed"
}

@test "--if-needed works with an empty hook path" {
  setup_finished_rehash
  export PYENV_HOOK_PATH=
  pyenv-rehash
  run pyenv-rehash --if-needed
  assert_success ""
}

@test "--if-needed rehashes if pyenv is updated or its path has changed" {
  setup_finished_rehash
  cp -R "${_PYENV_INSTALL_PREFIX}/libexec" "${PYENV_TEST_DIR}/libexec"
  find "${PYENV_TEST_DIR}/libexec" -exec touch -t 200001010000.00 {} +
  export PATH="${PYENV_TEST_DIR}/libexec:$PATH"
  run pyenv-rehash --if-needed
  assert_success "rehashed"
  run grep -F "${PYENV_TEST_DIR}/libexec/pyenv" "${PYENV_ROOT}/shims/python"
  assert_success

  touch -t 203001010000.00 "${PYENV_TEST_DIR}/libexec/pyenv-versions"
  run pyenv-rehash --if-needed
  assert_success "rehashed"
}

@test "replaces unusable files of the last rehash" {
  setup_finished_rehash
  chmod 000 "${PYENV_ROOT}/shims"/.pyenv-last-*
  skip_if_nonposix_security -r "${PYENV_ROOT}/shims/.pyenv-last-shim"
  run pyenv-rehash --if-needed
  assert_success "rehashed"
}

@test "works if a hook enables noclobber" {
  create_hook rehash noclobber.bash <<<'set -o noclobber'
  pyenv-rehash
  run pyenv-rehash
  assert_success ""
}

@test "doesn't remove a lock that another process acquires before exit" {
  create_hook rehash lock.bash <<'SH'
mv() { command mv "$@"; touch "$PROTOTYPE_SHIM_PATH"; }
SH
  run pyenv-rehash
  assert_success ""
  assert [ -e "${PYENV_ROOT}/shims/.pyenv-shim" ]
}

@test "sh-rehash in bash" {
  create_alt_executable_in_version "3.4" "python"
  PYENV_SHELL=bash run pyenv-sh-rehash
  assert_success "command pyenv rehash
hash -r 2>/dev/null || true"
}

@test "sh-rehash in bash (integration)" {
  create_alt_executable_in_version "3.4" "python"
  PYENV_SHELL=bash run eval "$(pyenv-sh-rehash)"
  assert_success
  assert [ -x "${PYENV_ROOT}/shims/python" ]
}

@test "sh-rehash in fish" {
  create_alt_executable_in_version "3.4" "python"
  PYENV_SHELL=fish run pyenv-sh-rehash
  assert_success "command pyenv rehash"
}

@test "sh-rehash in fish (integration)" {
  command -v fish >/dev/null || skip "-- fish not installed"
  create_alt_executable_in_version "3.4" "python"
  PYENV_SHELL=fish fish -Nc "source (pyenv-sh-rehash | psub)"
  assert_success
  assert [ -x "${PYENV_ROOT}/shims/python" ]
}

@test "sh-rehash in pwsh" {
  create_alt_executable_in_version "3.4" "python"
  PYENV_SHELL=pwsh run pyenv-sh-rehash
  assert_success "& (get-command pyenv -commandtype application) rehash"
}

@test "sh-rehash in pwsh (integration)" {
  command -v pwsh >/dev/null || skip "-- pwsh not installed"
  assert [ ! -x "${PYENV_ROOT}/shims/python" ]
  create_alt_executable_in_version "3.4" "python"
  run pwsh -nop -c -<<'!'
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $true
iex ((& pyenv init - pwsh) -join "`n")
& pyenv rehash
!
  assert_success ""
  assert [ -x "${PYENV_ROOT}/shims/python" ]
}

@test "shim sets _PYENV_SHIM_PATH when linked from elsewhere" {
  export PYENV_VERSION="custom"
  create_alt_executable python3
  #must stub pyenv before rehash 'cuz the path is hardcoded into shims
  create_stub pyenv <<!
[[ \$1 == 'exec' ]] && \
echo _PYENV_SHIM_PATH="\$_PYENV_SHIM_PATH"
!
  pyenv-rehash
  mkdir -p "${PYENV_TEST_DIR}/alt-shim"
  ln -s "${PYENV_ROOT}/shims/python3" "${PYENV_TEST_DIR}/alt-shim/python3"

  run "${PYENV_TEST_DIR}/alt-shim/python3"
  assert_success
  assert_output <<!
_PYENV_SHIM_PATH=${PYENV_TEST_DIR}/alt-shim
!

  run python3
  assert_success
  assert_output <<!
_PYENV_SHIM_PATH=
!
}
