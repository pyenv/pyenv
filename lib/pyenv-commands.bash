# The `pyenv commands' subcommand. See lib/pyenv.bash.

_pyenv_cmd_commands() {
  # Provide pyenv completions
  if [[ ${1:-} = "--complete" ]]; then
    echo --sh
    echo --no-sh
    exit
  fi

  sh=
  nosh=

  if [[ ${1:-} = "--sh" ]]; then
    sh=1
    shift
  elif [[ ${1:-} = "--no-sh" ]]; then
    nosh=1
    shift
  fi

  set -f
  IFS=: paths=($PATH)
  set +f

  shopt -s nullglob

  {
    if [[ -n $sh ]]; then
      for path in "${paths[@]}"; do
        for command in "${path}"/pyenv-sh-*; do
          [[ -f $command && -x $command ]] || continue
          echo "${command##*/pyenv-sh-}"
        done
      done
    else
      for path in "${paths[@]}"; do
        for command in "${path}"/pyenv-*; do
          [[ -f $command && -x $command && $command != *.dylib ]] || continue
          command="${command##*/pyenv-}"
          if [[ -n $nosh ]]; then
            if [[ ${command:0:3} != "sh-" ]]; then
              echo "$command"
            fi
          else
            echo "${command##sh-}"
          fi
        done
      done
    fi
  } | sort -u
}
