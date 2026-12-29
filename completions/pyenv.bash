_pyenv() {
  COMPREPLY=()
  local word="${COMP_WORDS[COMP_CWORD]}"

  if [ "$COMP_CWORD" -eq 1 ]; then
    COMPREPLY=( $(compgen -W "$(pyenv commands)" -- "$word") )
  else
    local words=("${COMP_WORDS[@]}")
    # Quoted because an unquoted `words[0]' is also a glob pattern (it matches a file `words0'):
    # with `nullglob', it would expand to nothing, so `unset' would remove nothing
    unset 'words[0]'
    unset "words[$COMP_CWORD]"
    local completions=$(pyenv completions "${words[@]}")
    COMPREPLY=( $(compgen -W "$completions" -- "$word") )
  fi
}

complete -F _pyenv pyenv
