# The `pyenv init' subcommand. See lib/pyenv.bash.

_pyenv_cmd_init() {
  # Provide pyenv completions
  if [ "${1:-}" = "--complete" ]; then
    echo -
    echo --path
    echo --install
    echo --no-push-path
    echo --no-rehash
    echo --detect-shell
    echo bash
    echo fish
    echo ksh
    echo pwsh
    echo zsh
    exit
  fi

  mode="help"
  no_push_path=
  no_rehash=
  shell=

  while [ "$#" -gt 0 ]; do
    case "$1" in
      -)
        mode="print"
        ;;
      --path)
        mode="path"
        ;;
      --install)
        mode="install"
        ;;
      --detect-shell)
        mode="detect-shell"
        ;;
      --no-push-path)
        no_push_path=1
        ;;
      --no-rehash)
        no_rehash=1
        ;;
      *)
        shell="$1"
        ;;
    esac
    shift
  done

  # If shell is not provided, detect it.
  if [ -z "$shell" ]; then
    if shell=$(tr '\0' ' ' 2>/dev/null </proc/"$PPID"/cmdline);then
      :
    else
      shell=$(ps p "$PPID" -o 'args=' 2>/dev/null || true)
    fi
    shell="${shell%% *}"
    shell="${shell##-}"
    shell="${shell:-${SHELL:-}}"
    shell="${shell##*/}"
    shell="${shell%%-*}"
    if [ "$mode" = "install" ]; then
      echo "pyenv: shell detected as $shell" >&2
    fi
  elif [ "$mode" = "install" ]; then
    echo "pyenv: configuring for $shell" >&2
  fi

  profile=
  rc=
  profile_explain=
  rc_explain=

  function main() {
    case "$mode" in
    "help")
      help_
      exit 1
      ;;
    "path")
      print_path
      print_rehash
      exit 0
      ;;
    "print")
      init_dirs
      print_path
      print_env
      print_completion
      print_rehash
      print_shell_function
      exit 0
      ;;
    "detect-shell")
      detect_profile
      print_detect_shell
      exit 0
      ;;
    "install")
      install_shell_startup_files
      exit 0
      ;;
    esac
    # should never get here
    exit 2
  }

  function detect_profile() {
    case "$shell" in
    bash )
      if [ -e "${HOME}/.bash_profile" ]; then
        profile='~/.bash_profile'
      else
        profile='~/.profile'
      fi
      profile_explain="~/.bash_profile if it exists, otherwise ~/.profile"
      rc='~/.bashrc'
      ;;
    fish )
      profile='~/.config/fish/config.fish'
      rc='~/.config/fish/config.fish'
      ;;
    pwsh )
      profile='~/.config/powershell/profile.ps1'
      rc='~/.config/powershell/profile.ps1'
      ;;
    zsh )
      profile='~/.zprofile'
      rc='~/.zshrc'
      ;;
    ksh | ksh93 | mksh )
      # There are two implementations of Korn shell: AT&T (ksh93) and Mir (mksh).
      # Systems may have them installed under those names, or as ksh, so those
      # are recognized here. The obsolete ksh88 (subsumed by ksh93) and pdksh
      # (subsumed by mksh) are not included, since they are unlikely to still
      # be in use as interactive shells anywhere.
      profile='~/.profile'
      rc='~/.profile'
      ;;
    * )
      profile=
      rc=
      profile_explain='your shell'\''s login startup file'
      rc_explain='your shell'\''s interactive startup file'
      ;;
    esac
  }

  function print_detect_shell() {
    echo "PYENV_SHELL_DETECT=$shell"
    echo "PYENV_PROFILE_DETECT=$profile"
    echo "PYENV_RC_DETECT=$rc"
  }

  function help_() {
    detect_profile
    {
      case "$shell" in
      fish )
        echo "# Add pyenv executable to PATH by running"
        echo "# the following interactively:"
        echo
        print_fish_user_path_setup
        echo
        echo "# Load pyenv automatically by appending"
        echo "# the following to ~/.config/fish/config.fish:"
        echo
        print_fish_shell_setup
        echo
        ;;
      pwsh )
        echo '# Load pyenv automatically by appending'
        echo "# the following to $profile :"
        echo
        print_pwsh_shell_setup
        ;;
      * )
        echo '# Load pyenv automatically by appending'
        echo -n "# the following to "
        if [[ "$profile" == "$rc" && -z $rc_explain ]]; then
          echo "${profile_explain:-$profile} :"
        else
          echo
          echo "# ${profile_explain:-$profile} (for login shells)"
          echo "# and ${rc_explain:-$rc} (for interactive shells) :"
        fi
        echo
        print_posix_shell_setup
        ;;
      esac
      echo
      echo '# Restart your shell for the changes to take effect.'
      echo
    } >&2
  }

  # True when tips/install should keep the portable default root form.
  function pyenv_root_is_default() {
    [[ -n ${HOME:-} && ${PYENV_ROOT} == "${HOME}/.pyenv" ]]
  }

  # Escape a value for inclusion inside double quotes in a POSIX shell script.
  function escape_for_double_quoted_posix() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//\$/\\\$}"
    s="${s//\`/\\\`}"
    printf '%s' "$s"
  }

  # Escape a value for inclusion inside double quotes in a fish script.
  function escape_for_double_quoted_fish() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//\$/\\\$}"
    printf '%s' "$s"
  }

  # Escape a value for inclusion inside single quotes in a PowerShell script.
  function escape_for_single_quoted_pwsh() {
    local s="$1"
    # Bash 3.2 (macOS / CI docker): avoid \' in ${//} replacement —
    # it becomes a literal backslash. Double single-quotes via a var instead.
    local q="'"
    s="${s//${q}/${q}${q}}"
    printf '%s' "$s"
  }

  # Emit the PYENV_ROOT assignment line for tips/--install (posix|fish|pwsh).
  # Portable default keeps $HOME / $Env:HOME; custom roots are quoted per target shell.
  function print_pyenv_root_assignment() {
    case "$1" in
    posix )
      if pyenv_root_is_default; then
        echo 'export PYENV_ROOT="$HOME/.pyenv"'
      else
        printf 'export PYENV_ROOT="%s"\n' "$(escape_for_double_quoted_posix "${PYENV_ROOT}")"
      fi
      ;;
    fish )
      if pyenv_root_is_default; then
        # Keep master's expandable $HOME form (fish expands unquoted $HOME).
        echo 'set -Ux PYENV_ROOT $HOME/.pyenv'
      else
        printf 'set -Ux PYENV_ROOT "%s"\n' "$(escape_for_double_quoted_fish "${PYENV_ROOT}")"
      fi
      ;;
    pwsh )
      if pyenv_root_is_default; then
        echo '$Env:PYENV_ROOT="$Env:HOME/.pyenv"'
      else
        # Single-quoted PowerShell literal: no $ / backtick expansion.
        printf "\$Env:PYENV_ROOT='%s'\n" "$(escape_for_single_quoted_pwsh "${PYENV_ROOT}")"
      fi
      ;;
    * )
      echo "pyenv: internal error: unknown shell family for PYENV_ROOT assignment: $1" >&2
      return 1
      ;;
    esac
  }

  function print_posix_shell_setup() {
    print_pyenv_root_assignment posix
    echo '[[ -d $PYENV_ROOT/bin ]] && export PATH="$PYENV_ROOT/bin:$PATH"'
    echo 'eval "$(pyenv init - '$shell')"'
  }

  function print_fish_shell_setup() {
    echo 'pyenv init - fish | source'
  }

  function print_fish_user_path_setup() {
    print_pyenv_root_assignment fish
    echo 'if functions -q fish_add_path'
    echo '  test -d $PYENV_ROOT/bin; and fish_add_path $PYENV_ROOT/bin'
    echo 'else'
    echo '  test -d $PYENV_ROOT/bin; and set -U fish_user_paths $PYENV_ROOT/bin $fish_user_paths'
    echo 'end'
  }

  function print_pwsh_shell_setup() {
    print_pyenv_root_assignment pwsh
    echo 'if (Test-Path -LP "$Env:PYENV_ROOT/bin" -PathType Container) {'
    echo '  $Env:PATH="$Env:PYENV_ROOT/bin:$Env:PATH" }'
    echo 'iex ((pyenv init -) -join "`n")'
  }

  function expand_home_path() {
    local path="$1"
    printf '%s\n' "${path/#\~/$HOME}"
  }

  function install_shell_startup_files() {
    if [[ -z "${HOME:-}" ]]; then
      echo "pyenv: HOME must be set to configure shell startup files" >&2
      return 1
    fi

    detect_profile

    local files=()
    local lines=()
    local profile_path rc_path setup

    case "$shell" in
    bash | zsh | ksh | ksh93 | mksh )
      rc_path="$(expand_home_path "$rc")"
      profile_path="$(expand_home_path "$profile")"
      setup="$(print_posix_shell_setup)"
      files=("$rc_path")
      lines=("$setup")
      if [[ $profile_path != "$rc_path" ]]; then
        files+=("$profile_path")
        lines+=("$setup")
      fi
      ;;
    fish )
      rc_path="$(expand_home_path "$rc")"
      files=("$rc_path")
      lines=("$(print_fish_shell_setup)")
      ;;
    pwsh )
      rc_path="$(expand_home_path "$rc")"
      files=("$rc_path")
      lines=("$(print_pwsh_shell_setup)")
      ;;
    * )
      echo "pyenv: cannot automatically configure startup files for $shell" >&2
      return 1
      ;;
    esac

    # Check every file before changing any of them, and report all problems at once.
    local index failed=
    for ((index = 0; index < ${#files[@]}; index++)); do
      check_startup_file "${files[$index]}" || failed=1
    done
    if [[ -n $failed ]]; then
      echo "pyenv: no files were changed." >&2
      echo "pyenv: review the files listed above and apply changes manually if necessary." >&2
      echo "pyenv: run \`pyenv init $shell\` to see the suggested setup." >&2
      return 1
    fi

    if [[ $shell == fish ]]; then
      echo "pyenv: setting fish universal variables for PYENV_ROOT and PATH" >&2
      install_fish_user_paths || return 1
    fi

    for ((index = 0; index < ${#files[@]}; index++)); do
      echo "pyenv: adding configuration to ${files[$index]}" >&2
      append_lines "${files[$index]}" "${lines[$index]}"
    done
  }

  # Report (and return non-zero) if a startup file can't be safely appended to.
  function check_startup_file() {
    local file="$1"
    local grep_status

    # A broken symbolic link is the same as a missing file.
    if [[ ! -e $file ]]; then
      check_startup_file_creatable "$file"
      return
    fi

    # Some unusual file types (e.g. a pipe) can cause grep to hang;
    # Busybox grep reports no match for a directory instead of an error.
    # So need to check the file type before reading.
    # A symlink to a regular file also passes `[[ -f ]]`.
    if [[ ! -f $file ]]; then
      echo "pyenv: $file is not a regular file" >&2
      return 1
    elif grep -qFi pyenv "$file"; then
      echo "pyenv: cannot automatically apply changes to $file: it appears to already contain Pyenv-related code." >&2
      return 1
    else
      grep_status=$?
      # Some greps report no match for a directory instead of an error.
      if [[ $grep_status != 1 ]]; then
        # assuming grep has printed its own message about the underlying problem
        echo "pyenv: failed to inspect $file" >&2
        return "$grep_status"
      fi
    fi

    if [[ ! -w $file ]]; then
      echo "pyenv: $file is not writable" >&2
      return 1
    fi
  }

  # A missing file is created by `append_lines` with `mkdir -p` and `>>`,
  # so its closest existing parent directory must be writable.
  # Through a broken symbolic link, `>>` creates the file the link points to,
  # but not that file's directory, so that directory must already exist.
  function check_startup_file_creatable() {
    local file="$1"
    local target="$1"
    local dir link depth=0

    while [[ -L $target ]] && (( depth++ < 40 )); do
      link="$(readlink "$target")" || break
      if [[ $link != /* && $target == */* ]]; then
        link="${target%/*}/$link"
      fi
      target="$link"
    done

    if [[ $target != "$file" ]]; then
      dir=.
      if [[ $target == */* ]]; then
        dir="${target%/*}"
        dir="${dir:-/}"
      fi
    else
      dir="$file"
      while [[ $dir == */* ]]; do
        dir="${dir%/*}"
        dir="${dir:-/}"
        if [[ -e $dir || -L $dir ]]; then
          break
        fi
      done
      if [[ ! -e $dir && ! -L $dir ]]; then
        dir=.
      fi
    fi

    if [[ -L $target || ! -d $dir || ! -w $dir || ! -x $dir ]]; then
      echo "pyenv: cannot create $file" >&2
      return 1
    fi
  }

  function install_fish_user_paths() {
    local fish_setup

    if ! command -v fish >/dev/null; then
      echo "pyenv: fish is not available to configure fish universal variables" >&2
      return 1
    fi

    fish_setup="$(print_fish_user_path_setup)"
    if ! fish -c "$fish_setup"; then
      echo "pyenv: failed to configure fish universal variables" >&2
      return 1
    fi
  }

  function append_lines() {
    local file="$1"
    local lines="$2"
    local dir last_char

    dir="${file%/*}"
    if [[ $dir != "$file" ]]; then
      mkdir -p "$dir"
    fi

    if [[ -s $file ]]; then
      last_char="$(tail -c 1 "$file")" || return 1
      if [[ -n $last_char ]]; then
        echo >> "$file"
      fi
    fi

    printf '%s\n' "$lines" >> "$file"
  }

  function init_dirs() {
    mkdir -p "${PYENV_ROOT}/"{shims,versions}
  }

  function print_path() {
    # if no_push_path is set, guard the PATH manipulation with a check on whether
    # the shim is already in the PATH.
    if [ -n "$no_push_path" ]; then
      case "$shell" in
        fish )
            echo 'if not contains -- "'"${PYENV_ROOT}/shims"'" $PATH'
            print_path_prepend_shims
            echo 'end'
            ;;
        pwsh )
            echo 'if ( $Env:PATH -notmatch "'"${PYENV_ROOT}/shims"'" ) {'
            print_path_prepend_shims
            echo '}'
            ;;
        * )
            echo 'if [[ ":$PATH:" != *'\':"${PYENV_ROOT}"/shims:\''* ]]; then'
            print_path_prepend_shims
            echo 'fi'
            ;;
      esac
    else
      case "$shell" in
        fish )
          echo 'while set pyenv_index (contains -i -- "'"${PYENV_ROOT}/shims"'" $PATH)'
          echo 'set -eg PATH[$pyenv_index]; end; set -e pyenv_index'
          print_path_prepend_shims
          ;;
        pwsh )
          echo '$Env:PATH="$(($Env:PATH -split '"':'"' | where { -not ($_ -match '"'${PYENV_ROOT}/shims'"') }) -join '"':'"')"'
          print_path_prepend_shims
          ;;
        zsh )
          echo 'path=("${(@)path[@]:#"${PYENV_ROOT}/shims"}")'
          print_path_prepend_shims
          ;;
        * )
          # Some distros (notably Debian-based) set Bash's SSH_SOURCE_BASHRC compilation option
          # that makes it source `bashrc` under SSH even when not interactive.
          # This is inhibited by a guard in Debian's stock `bashrc` but some people remove it
          # in order to get proper environment for noninteractive remote commands
          # (SSH provides /etc/ssh/sshrc and ~/.ssh/rc for that but no-one seems to use them for some reason).
          # This has caused an infinite `bashrc` execution loop for those people in the below nested Bash invocation (#2367).
          # --norc negates this behavior of such a customized Bash.
          echo 'PATH="$(bash --norc -ec '\''IFS=:; paths=($PATH); '
          echo 'for i in ${!paths[@]}; do '
          echo 'if [[ ${paths[i]} == "'\'\'"${PYENV_ROOT}/shims"\'\''" ]]; then unset '\'\\\'\''paths[i]'\'\\\'\''; '
          echo 'fi; done; '
          echo 'echo "${paths[*]}"'\'')"'
          print_path_prepend_shims
          ;;
      esac
    fi
  }

  function print_path_prepend_shims() {
      case "$shell" in
        fish )
            echo 'set -gx PATH '\'"${PYENV_ROOT}/shims"\'' $PATH'
            ;;
        pwsh )
            echo '$Env:PATH="'"${PYENV_ROOT}"'/shims:$Env:PATH"'
            ;;
        * )
            echo 'export PATH="'"${PYENV_ROOT}"'/shims:${PATH}"'
            ;;
      esac
  }

  function print_env() {
    case "$shell" in
    fish )
      echo "set -gx PYENV_SHELL $shell"
      ;;
    pwsh )
      echo '$Env:PYENV_SHELL="'"$shell"'"'
      ;;
    * )
      echo "export PYENV_SHELL=$shell"
      ;;
    esac
  }

  function print_completion() {
    completion="${_PYENV_INSTALL_PREFIX}/completions/pyenv.${shell}"
    if [ -r "$completion" ]; then
      case "$shell" in
      pwsh )
        echo "iex (gc $completion -Raw)"
        ;;
      * )
        echo "source '$completion'"
        ;;
      esac
    fi
  }

  function print_rehash() {
    if [ -z "$no_rehash" ]; then
      case "$shell" in
      pwsh )
        echo '& pyenv rehash'
        ;;
      * )
        echo 'command pyenv rehash'
        ;;
      esac
    fi
  }

  function print_shell_function() {
    commands=($(_pyenv_exec commands --sh))
    case "$shell" in
    fish )
      echo \
  'function pyenv
  set command $argv[1]
  set -e argv[1]

  switch "$command"
  case '"${commands[*]}"'
    source (pyenv "sh-$command" $argv|psub)
  case "*"
    command pyenv "$command" $argv
  end
end'
      ;;
    pwsh )
      cat <<EOS
function pyenv {
  \$command=""
  if ( \$args.Count -gt 0 ) {
    \$command, \$args = \$args
  }

  if ( ("${commands[*]}" -split ' ') -contains \$command ) {
    \$shell_cmds = (& (get-command -commandtype application pyenv -totalcount 1) sh-\$command \$args)
    if ( \$shell_cmds.Count -gt 0 ) {
      iex (\$shell_cmds -join "\`n")
    }
  } else {
    & (get-command -commandtype application pyenv -totalcount 1) \$command \$args
  }
}
EOS
      ;;
    ksh | ksh93 | mksh )
      echo \
  'function pyenv {
  typeset command=${1:-}'
      ;;
    * )
      echo \
  'pyenv() {
  local command=${1:-}'
      ;;
    esac

    if [ "$shell" != "fish" ] && [ "$shell" != "pwsh" ]; then
      IFS="|"
      echo \
  '  [ "$#" -gt 0 ] && shift
  case "$command" in
  '"${commands[*]:-/}"')
    eval "$(pyenv "sh-$command" "$@")"
    ;;
  *)
    command pyenv "$command" "$@"
    ;;
  esac
}'
    fi
  }

  main
}
