# The `pyenv sh-shell' subcommand. See lib/pyenv.bash.

_pyenv_cmd_sh_shell() {
  # Provide pyenv completions
  if [ "${1:-}" = "--complete" ]; then
    echo --unset
    echo system
    _pyenv_exec versions --bare
  fi

  versions=("$@")
  shell="$(basename "${PYENV_SHELL:-${SHELL:-}}")"

  if ! ((${#versions[@]})); then
    if [ -z "${PYENV_VERSION:-}" ]; then
      echo "pyenv: no shell-specific version configured" >&2
      exit 1
    else
      echo 'echo "$PYENV_VERSION"'
      exit
    fi
  fi

  if [ "${versions[0]}" = "--unset" ]; then
    case "$shell" in
    fish )
      echo 'set -gu PYENV_VERSION_OLD "$PYENV_VERSION"'
      echo "set -e PYENV_VERSION"
      ;;
    pwsh )
      echo '$Env:PYENV_VERSION, $Env:PYENV_VERSION_OLD = $null, $Env:PYENV_VERSION'
      ;;
    * )
      echo 'PYENV_VERSION_OLD="${PYENV_VERSION-}"'
      echo "unset PYENV_VERSION"
      ;;
    esac
    exit
  fi

  if [ "${versions[0]}" = "-" ]; then
    case "$shell" in
    fish )
      cat <<EOS
if set -q PYENV_VERSION_OLD
  if [ -n "\$PYENV_VERSION_OLD" ]
    set PYENV_VERSION_OLD_ "\$PYENV_VERSION"
    set -gx PYENV_VERSION "\$PYENV_VERSION_OLD"
    set -gu PYENV_VERSION_OLD "\$PYENV_VERSION_OLD_"
    set -e PYENV_VERSION_OLD_
  else
    set -gu PYENV_VERSION_OLD "\$PYENV_VERSION"
    set -e PYENV_VERSION
  end
else
  echo "pyenv: PYENV_VERSION_OLD is not set" >&2
  false
end
EOS
      ;;
    pwsh )
      cat <<EOS
if ( Get-Item -Path Env:\PYENV_VERSION* ) {
  \$Env:PYENV_VERSION, \$Env:PYENV_VERSION_OLD = \$Env:PYENV_VERSION_OLD, \$Env:PYENV_VERSION
} else {
  Write-Error "pyenv: Env:PYENV_VERSION_OLD is not set"
  return \$false
}
EOS
      ;;
    * )
      cat <<EOS
if [ -n "\${PYENV_VERSION_OLD+x}" ]; then
  if [ -n "\$PYENV_VERSION_OLD" ]; then
    PYENV_VERSION_OLD_="\${PYENV_VERSION-}"
    export PYENV_VERSION="\$PYENV_VERSION_OLD"
    PYENV_VERSION_OLD="\$PYENV_VERSION_OLD_"
    unset PYENV_VERSION_OLD_
  else
    PYENV_VERSION_OLD="\${PYENV_VERSION-}"
    unset PYENV_VERSION
  fi
else
  echo "pyenv: PYENV_VERSION_OLD is not set" >&2
  false
fi
EOS
      ;;
    esac
    exit
  fi

  # Make sure the specified version is installed.
  _pyenv_try prefix "${versions[@]}" >/dev/null
  if [ "$_pyenv_status" -eq 0 ]; then
    OLDIFS="$IFS"
    IFS=: version="${versions[*]}"
    IFS="$OLDIFS"
    if [ "$version" != "${PYENV_VERSION:-}" ]; then
      case "$shell" in
      fish )
        echo 'set -gu PYENV_VERSION_OLD "$PYENV_VERSION"'
        echo "set -gx PYENV_VERSION \"$version\""
        ;;
      pwsh )
        echo '$Env:PYENV_VERSION, $Env:PYENV_VERSION_OLD = "'"${version}"'", $Env:PYENV_VERSION'
        ;;
      * )
        echo 'PYENV_VERSION_OLD="${PYENV_VERSION-}"'
        echo "export PYENV_VERSION=\"${version}\""
        ;;
      esac
    fi
  else
    echo "false"
    exit 1
  fi
}
