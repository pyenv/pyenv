# The `pyenv rehash' subcommand. See lib/pyenv.bash.

_pyenv_cmd_rehash() {
  SHIM_PATH="${PYENV_ROOT}/shims"
  PROTOTYPE_SHIM_PATH="${SHIM_PATH}/.pyenv-shim"

  # Create the shims directory if it doesn't already exist.
  mkdir -p "$SHIM_PATH"

  last_acquire_error=
  tested_for_other_write_errors=

  acquire_lock() {
    local ret=
    # An old lock file is presumed stale. We assume no healthy rehash takes this long.
    # The time is picked very small so that a killed rehash holds up new shell sessions
    # for as little as possible
    find "$PROTOTYPE_SHIM_PATH" -mmin +2 -exec rm -f {} \; 2>/dev/null || true
    set -o noclobber
    last_acquire_error="$( { ( echo -n > "$PROTOTYPE_SHIM_PATH"; ) 2>&1 1>&3 3>&1-; } 3>&1)" \
      && trap release_lock EXIT \
      || {
        # Linux Landlock and MacOS Seatbelt sandbox subsystems return false information in access(),
        # making -w "$SHIM_PATH" not catch the fact that the shims dir is not writable in this case.
        # Bash doesn't provide access to errno to check for non-EEXIST error code in `echo >'.
        # So check for writablity by trying to write to a different file,
        # in a way that taxes the usual use case as little as possible.
        if [[ -z $tested_for_other_write_errors ]]; then
          # if lots of (50+) rehashes run concurrently, another concurrent rehash
          # may delete the temporary file in remove_*_shims() before we do so
          ( t="$(TMPDIR="$SHIM_PATH" mktemp)" && rm -f "$t" ) \
            && tested_for_other_write_errors=1 \
            || { echo "pyenv: cannot rehash: $SHIM_PATH isn't writable" >&2
                 set +o noclobber
                 exit 1; }
        fi
        ret=1
      }
    set +o noclobber
    [[ -z $ret ]]
  }

  remove_prototype_shim() {
    rm -f "$PROTOTYPE_SHIM_PATH"
  }

  release_lock() {
    remove_prototype_shim
    trap - EXIT
  }

  if [ ! -w "$SHIM_PATH" ]; then
    echo "pyenv: cannot rehash: $SHIM_PATH isn't writable" >&2
    exit 1
  fi

  acquired=
  start=$SECONDS
  PYENV_REHASH_TIMEOUT=${PYENV_REHASH_TIMEOUT:-60}
  while (( SECONDS <= start + PYENV_REHASH_TIMEOUT )); do
    if acquire_lock; then
      acquired=1
      break
    else
      # POSIX sleep(1) doesn't provide subsecond precision, but many others do
      sleep 0.1 2>/dev/null || sleep 1
    fi
  done

  if [ -z "${acquired}" ]; then
    if [[ -n "${tested_for_other_write_errors:-}" ]]; then
        echo "pyenv: cannot rehash: couldn't acquire lock"\
          "$PROTOTYPE_SHIM_PATH for $PYENV_REHASH_TIMEOUT seconds. Last error message:" >&2
        echo "$last_acquire_error" >&2
    fi
    exit 1
  fi
  tested_for_other_write_errors=

  # The prototype shim file is a script that runs `pyenv exec` with
  # its filename and any arguments. This file is copied
  # for every executable and then removed. It also serves as a lock.
  create_prototype_shim() {
    local pyenv_path
    pyenv_path="$(command -v pyenv)" || true
    cat > "$PROTOTYPE_SHIM_PATH" <<SH
#!/usr/bin/env bash
set -e
[ -n "\$PYENV_DEBUG" ] && set -x

program="\${0##*/}"

export PYENV_ROOT="$PYENV_ROOT"
SHIM_PATH=\${0%/*}
if [[ \$SHIM_PATH != "$PYENV_ROOT/shims" ]]; then
  export _PYENV_SHIM_PATH="\$SHIM_PATH"
fi
SH
    if [ "$pyenv_path" -ef "$_PYENV_LIB_LIBEXEC_DIR/pyenv" ] && [ -f "${pyenv_path%/*}/../lib/pyenv.bash" ]; then
      # This pyenv's own `pyenv' can be sourced rather than launched, which saves
      # launching a second script per shim call (#3674). A version of it without
      # lib/, which can't, is launched as before.
      cat >> "$PROTOTYPE_SHIM_PATH" <<SH
if [ -f "${pyenv_path%/*}/../lib/pyenv.bash" ]; then
  source "$pyenv_path" exec "\$program" "\$@"
fi
SH
    fi
    cat >> "$PROTOTYPE_SHIM_PATH" <<SH
exec "$pyenv_path" exec "\$program" "\$@"
SH
    chmod +x "$PROTOTYPE_SHIM_PATH"
    local LC_ALL=C
    IFS= read -r -d '' PROTOTYPE_SHIM_CONTENTS < "$PROTOTYPE_SHIM_PATH" || true
    PROTOTYPE_SHIM_READ_SIZE=$((${#PROTOTYPE_SHIM_CONTENTS} + 1))
  }

  # Install a shim when it is first registered, replacing an existing copy
  # if it was overwritten. Hooks can then customize it without a later
  # registration overwriting their changes.
  install_shims() {
    local shim file shim_contents
    # Count bytes consistently across Bash versions, including multibyte paths.
    local LC_ALL=C
    for shim; do
      file="${SHIM_PATH}/${shim}"
      if [[ -f "$file" || ( -L "$file" && ! -e "$file" ) ]]; then
        shim_contents=
        # Read with a builtin to avoid a subprocess per shim. A successful
        # read means a NUL or extra character was found. Limit the read in
        # case a large file was accidentally written over a shim.
        if IFS= read -r -d '' -n "$PROTOTYPE_SHIM_READ_SIZE" shim_contents 2>/dev/null < "$file" || [[ $shim_contents != "$PROTOTYPE_SHIM_CONTENTS" ]]; then
          rm -f "$file"
        fi
      fi
      [ -e "$file" ] || cp "$PROTOTYPE_SHIM_PATH" "$file"
    done
  }

  # The basename of each argument passed to `make_shims` will be
  # registered for installation as a shim. In this way, plugins may call
  # `make_shims` with a glob to register many shims at once.
  make_shims() {
    local file shim
    for file; do
      shim="${file##*/}"
      register_shim "$shim"
    done
  }

  if ((${BASH_VERSINFO[0]} > 3)); then

    declare -A registered_shims=()

    # Registers the name of a shim to be generated.
    register_shim() {
      if [[ ! ${registered_shims["$1"]:-} ]]; then
        install_shims "$1"
        registered_shims["$1"]=1
      fi
    }

    # Install all shims registered via `make_shims` or `register_shim` directly.
    install_registered_shims() {
      local shim file
      # The Bash < 4.4 bug treating empty arrays as unset
      # does not affect "${!var[@]}"
      for shim in "${!registered_shims[@]}"; do
        file="${SHIM_PATH}/${shim}"
        [ -e "$file" ] || cp "$PROTOTYPE_SHIM_PATH" "$file"
      done
    }

    # Once the registered shims have been installed, we make a second pass
    # over the contents of the shims directory. Any file that is present
    # in the directory but has not been registered as a shim should be
    # removed.
    remove_stale_shims() {
      local shim
      for shim in "$SHIM_PATH"/*; do
        if [[ ! ${registered_shims["${shim##*/}"]:-} ]]; then
          rm -f "$shim"
        fi
      done
    }

  else # Same for bash < 4.

      # Joining on / lets Bash 3 match complete names without splitting them.
      registered_shims=()

      register_shim() {
        local IFS=/
        if [[ "/${registered_shims[*]-}/" != *"/$1/"* ]]; then
          install_shims "$1"
          registered_shims+=("$1")
        fi
      }

      install_registered_shims() {
        local shim file
        for shim in ${registered_shims[@]+"${registered_shims[@]}"}; do
          file="${SHIM_PATH}/${shim}"
          [ -e "$file" ] || cp "$PROTOTYPE_SHIM_PATH" "$file"
        done
      }

      remove_stale_shims() {
        local shim IFS=/
        local names="/${registered_shims[*]-}/"
        for shim in "$SHIM_PATH"/*; do
          if [[ "$names" != *"/${shim##*/}/"* ]]; then
            rm -f "$shim"
          fi
        done
      }
  fi

  shopt -s nullglob

  # Create the prototype shim, then register shims for all known
  # executables.
  create_prototype_shim
  executables="$(_pyenv_exec versions --executables)"
  OLDIFS="$IFS"
  IFS=/
  set -f
  make_shims $executables
  set +f
  IFS="$OLDIFS"

  # Allow plugins to register shims.
  _pyenv_get_hooks rehash
  scripts=("${_pyenv_hooks[@]+"${_pyenv_hooks[@]}"}")
  # bash < 4.4 (incl. macOS's 3.2) treats an empty array as unbound under set -u,
  # and hooks are third-party code, so relax nounset while sourcing them
  set +u
  for script in "${scripts[@]}"; do
    source "$script"
  done
  set -u

  install_registered_shims
  remove_stale_shims
}
