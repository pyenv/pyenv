# The `pyenv versions' subcommand. See lib/pyenv.bash.

# Set the array _pyenv_result to the versions that `pyenv versions --bare
# --skip-envs' lists, unsorted.
_pyenv_versions_installed() {
  local path noglob= dotglob= nullglob=
  _pyenv_result=()
  [[ $- == *f* ]] && noglob=1
  shopt -q dotglob && dotglob=1
  shopt -q nullglob && nullglob=1
  set +f
  shopt -s dotglob nullglob
  for path in "${PYENV_ROOT}/versions"/*; do
    if [ -d "$path" ]; then
      _pyenv_result+=("${path##*/}")
    fi
  done
  [ -n "$dotglob" ] || shopt -u dotglob
  [ -n "$nullglob" ] || shopt -u nullglob
  [ -z "$noglob" ] || set -f
}

_pyenv_cmd_versions() {
  bare=
  skip_aliases=
  skip_envs=
  executables=
  known=

  # Provide pyenv completions
  for arg; do
    case "$arg" in
    --complete )
      echo --bare
      echo --skip-aliases
      echo --skip-envs
      echo --known
      exit ;;
    --executables ) executables=1; break ;;
    -k | --known ) known=1 ;;
    --bare ) bare=1 ;;
    --skip-aliases ) skip_aliases=1 ;;
    --skip-envs ) skip_envs=1 ;;
    * )
      _pyenv_run help --usage versions >&2
      exit 1
      ;;
    esac
  done


  versions_dir="${PYENV_ROOT}/versions"

  # Fast path for rehash: skip filtering and link resolution
  if [[ -n "$executables" ]]; then
    if [ -d "$versions_dir" ]; then
      # Avoid locale-aware collation when expanding the globs.
      LC_COLLATE=C
      shopt -s dotglob nullglob
      files=("$versions_dir"/*/bin/* "$versions_dir"/*/envs/*/bin/*)
      if (( ${#files[@]} )); then
        # Deduplicate byte for byte. Only NUL and / are impossible in a
        # basename, and command substitution cannot carry NUL.
        printf '%s\0' "${files[@]##*/}" | LC_ALL=C sort -zu | LC_ALL=C tr '\0' /
      fi
      shopt -u dotglob nullglob
    fi
    exit 0
  fi

  # An alias to `pyenv-install --list'
  if [[ -n "$known" ]]; then
    _pyenv_exec install --list ${bare:+--bare}
  fi

  if enable -f "$_PYENV_LIB_LIBEXEC_DIR"/pyenv-realpath.dylib realpath 2>/dev/null; then
    _pyenv_realpath() {
      builtin realpath "$1"
    }
  else
    if [ -n "${PYENV_NATIVE_EXT:-}" ]; then
      echo "pyenv: failed to load \`realpath' builtin" >&2
      exit 1
    fi

    READLINK="$(type -P readlink || true)"
    if [ -z "${READLINK}" ]; then
      echo "pyenv: cannot find readlink - are you missing GNU coreutils?" >&2
      exit 1
    fi

    _pyenv_resolve_link() {
      "$READLINK" "$1"
    }

    _pyenv_realpath() {
      local path="$1"
      local name

      # Use a subshell to avoid changing the current path
      (
      while [ -n "$path" ]; do
        name="${path##*/}"
        [ "$name" = "$path" ] || cd "${path%/*}"
        # Only a symlink needs resolving; this saves running readlink
        if [ -L "$name" ]; then
          path="$(_pyenv_resolve_link "$name" || true)"
        else
          path=
        fi
      done

      echo "${PWD}/$name"
      )
    }
  fi

  if [ -d "$versions_dir" ]; then
    real_versions_dir="$(_pyenv_realpath "$versions_dir")"
  fi

  if ((${BASH_VERSINFO[0]} > 3)); then
    declare -A current_versions=()
  else
    current_versions=()
  fi
  if [[ -n $bare ]]; then
    include_system=
  else
    hit_prefix="* "
    miss_prefix="  "
    _pyenv_capture version_names version-name
    OLDIFS="$IFS"
    IFS=:
    # VAR=() of unquoted value does glob expansion (against the current dir's contents) after IFS-splitting
    # which is undesired
    set -f
    if ((${BASH_VERSINFO[0]} > 3)); then
      for i in $version_names; do
        current_versions["$i"]="1"
      done
    else
      current_versions=($version_names)
    fi
    set +f
    IFS="$OLDIFS"
    include_system="1"
  fi

  num_versions=0

  _pyenv_versions_exists() {
    local car="$1"
    local cdar
    shift
    for cdar in "$@"; do
      if [ "${car}" == "${cdar}" ]; then
        return 0
      fi
    done
    return 1
  }

  _pyenv_print_version() {
    local version="${1:?}"
    if [[ -n $bare ]]; then
      echo "$version"
      return
    fi
    local path="${2:?}"
    if [[ -L "$path" ]]; then
      # Only resolve the link itself for printing, do not resolve further.
      # Doing otherwise would misinform the user of what the link contains.
      version_repr="$version --> $(readlink "$path")"
    else
      version_repr="$version"
    fi
    if ((${BASH_VERSINFO[0]} > 3)) && [[ -n ${current_versions["$1"]:-} ]]; then
      echo "${hit_prefix}${version_repr} (set by $(_pyenv_exec version-origin))"
    elif (( ${BASH_VERSINFO[0]} <= 3 )) && _pyenv_versions_exists "$1" "${current_versions[@]+"${current_versions[@]}"}"; then
      echo "${hit_prefix}${version_repr} (set by $(_pyenv_exec version-origin))"
    else
      echo "${miss_prefix}${version_repr}"
    fi
    num_versions=$((num_versions + 1))
  }

  # Include "system" in the non-bare output, if it exists
  if [[ -n $include_system ]]; then
    for python_name in python python3 python2; do
      PYENV_VERSION=system _pyenv_try which "$python_name" --skip-advice >/dev/null 2>&1
      [ "$_pyenv_status" -ne 0 ] || break
    done
    if [ "$_pyenv_status" -eq 0 ]; then
      _pyenv_print_version system "/"
    fi
  fi

  shopt -s dotglob nullglob
  versions_dir_entries=("$versions_dir"/*)
  if sort --version-sort </dev/null >/dev/null 2>&1; then
      # system sort supports version sorting
      OLDIFS="$IFS"
      # VAR=() of unquoted value does glob expansion (against the current dir's contents) after IFS-splitting
      # which is undesired
      set -f
      IFS=$'\n'
      versions_dir_entries=($(
          printf "%s\n" "${versions_dir_entries[@]:-}" |
          sort --version-sort
      ))
      set +f
      IFS="$OLDIFS"
  fi

  # $versions_dir and its entries may be symlinks but this should not matter.
  # So walk the logical structure --
  # but to compare whether one is a descendant of the other, use real structure.
  for path in ${versions_dir_entries[@]+"${versions_dir_entries[@]}"}; do
    if [ -d "$path" ]; then
      if [[ -n $skip_aliases && -L $path ]]; then
        target="$(_pyenv_realpath "${real_versions_dir}/${path##*/}")"
        [ "${target%/*}" == "$real_versions_dir" ] && continue
        [ "${target%/*/envs/*}" == "$real_versions_dir" ] && continue
      fi
      _pyenv_print_version "${path##*/}" "$path"
      # virtual environments created by anaconda/miniconda/pyenv-virtualenv
      if [[ -z $skip_envs ]]; then
        for env_path in "${path}/envs/"*; do
          if [ -d "${env_path}" ]; then
            _pyenv_print_version "${env_path#"${versions_dir}"/}" "${env_path}"
          fi
        done
      fi
    fi
  done
  shopt -u dotglob nullglob

  if [[ $num_versions -eq 0 && -n $include_system ]]; then
    echo "Warning: no Python detected on the system" >&2
    exit 1
  fi
}
