# The `pyenv local' subcommand. See lib/pyenv.bash.

_pyenv_cmd_local() {
  # Provide pyenv completions
  if [ "${1:-}" = "--complete" ]; then
    echo --add
    echo --append
    echo --force
    echo --prepend
    echo --unset
    echo system
    _pyenv_exec versions --bare
  fi

  mode="print"
  set_mode="overwrite"
  force=

  while [[ $# -gt 0 ]]
  do
      case "$1" in
          -f|--force)
              force=1
              ;;
          --add|--append)
              mode="set"
              set_mode="append"
              ;;
          --prepend)
              mode="set"
              set_mode="prepend"
              ;;
          --unset)
              mode="unset"
              ;;
          *)
              break
              ;;
      esac
      shift
  done
  versions=("$@")
  if [[ $mode == "print" ]] && ((${#versions[@]})); then
    mode="set"
  fi


  if [[ $mode == "unset" ]]; then
    if ((${#versions[@]})); then
      echo "pyenv: \`--unset' does not accept arguments" >&2
      exit 1
    fi
    rm -f .python-version
    exit
  fi

  if [[ $mode == "set" ]] && ! ((${#versions[@]})); then
      echo "pyenv: \`--add'/\`--append'/\`--prepend' requires a version argument" >&2
      exit 1
  fi

  existing=()
  if [[ $mode != "set" || $set_mode != "overwrite" ]]; then
    _pyenv_capture version_file version-file "$PWD"
    if [ "$_pyenv_status" -eq 0 ]; then
      _pyenv_capture version_names version-file-read "$version_file"
      OLDIFS="$IFS"
      # VAR=() of unquoted value does glob expansion (against the current dir's contents) after IFS-splitting
      # which is undesired
      set -f
      IFS=: existing=($version_names)
      set +f
      IFS="$OLDIFS"
    fi
    if [[ $mode == "print" ]]; then
      if ((${#existing[@]})); then
        printf '%s\n' "${existing[@]}"
        exit
      else
        echo "pyenv: no local version configured for this directory" >&2
        exit 1
      fi
    fi
  fi

  case $set_mode in
    overwrite)
      # should always be non-empty, otherwise it'd be in print mode
      combined=("${versions[@]}")
      ;;
    append)
      combined=(${existing[@]+"${existing[@]}"} "${versions[@]}")
      ;;
    prepend)
      combined=("${versions[@]}" ${existing[@]+"${existing[@]}"})
      ;;
    *)
      echo "pyenv-local: internal error: unknown set_mode \`$set_mode'" >&2
      exit 1
      ;;
  esac

  deduped=()
  for candidate in "${combined[@]}"; do
    seen=
    for item in ${deduped[@]+"${deduped[@]}"}; do
      if [[ $item == "$candidate" ]]; then
        seen=1
        break
      fi
    done
    if [[ -z $seen ]]; then
      deduped+=("$candidate")
    fi
  done

  _pyenv_exec version-file-write ${force:+-f }.python-version "${deduped[@]}"
}
