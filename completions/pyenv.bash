_pyenv() {
  COMPREPLY=()
  local word="${COMP_WORDS[COMP_CWORD]}"

  if [ "$COMP_CWORD" -eq 1 ]; then
    COMPREPLY=( $(compgen -W "$(pyenv commands)" -- "$word") )
  else
    local words=("${COMP_WORDS[@]}")
    # In `unset name`, unquoted name with glob characters is subject to pattern expansion against the filesystem.
    # With `nullglob' set in user shell, it would likely expand to nothing, so `unset' would remove nothing
    # https://stackoverflow.com/questions/54454246/array-element-not-unset-when-nullglob-is-set
    unset 'words[0]'
    unset "words[$COMP_CWORD]"
    local completions=$(pyenv completions "${words[@]}")
    COMPREPLY=( $(compgen -W "$completions" -- "$word") )
  fi
}

complete -F _pyenv pyenv
