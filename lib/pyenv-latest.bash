# The `pyenv latest' subcommand. See lib/pyenv.bash.

_pyenv_cmd_latest() {
  set -f

  # Provide pyenv completions
  if [ "${1:-}" = "--complete" ]; then
    echo --known
    echo --pre
    echo --prerelease
    exit
  fi

  FROM_KNOWN=
  PRERELEASE=
  BYPASS=
  FORCE=

  while [[ $# -gt 0 ]]
  do
      case "$1" in
          -k|--known)
              FROM_KNOWN=1
              ;;
          --pre|--prerelease)
              PRERELEASE=1
              ;;
          -b|--bypass)
              BYPASS=1
              ;;
          -f|--force)
              FORCE=1
              BYPASS=1
              ;;
          *)
              break
              ;;
      esac
      shift
  done

  prefix="${1:-}"
  exitcode=0

  IFS=$'\n'

      if [[ -z "$FROM_KNOWN" ]]; then
          if [[ -d $PYENV_ROOT/versions/$prefix ]]; then
              echo "$prefix"
              exit $exitcode;
          fi
          if _pyenv_is_own_cmd versions && [ -z "${PYENV_NATIVE_EXT:-}" ]; then
              _pyenv_load versions
              _pyenv_versions_installed
              DEFINITION_CANDIDATES=( ${_pyenv_result[@]+"${_pyenv_result[@]}"} )
          else
              DEFINITION_CANDIDATES=( $(_pyenv_exec versions --bare --skip-envs) )
          fi
      else
          DEFINITION_CANDIDATES=( $(_pyenv_exec install --list --bare) )
      fi

      suffix=
      if [[ $prefix =~ ^(.*[0-9])t$ ]]; then
          suffix="t"
          prefix="${BASH_REMATCH[1]}"
      fi

      # Filtered in Bash since this runs on every shim call if a prefix is selected.
      # Match prerelease tag/number and free-threaded 't' suffix once so filtering
      # and sorting share a single regex and never drift out of sync.
      # Capture groups:
      #   1: base version (with trailing '-' for hyphenated prereleases)
      #   2: prerelease tag (alpha|beta|a|b|rc)
      #   3: optional prerelease number
      #   4: optional free-threaded 't' suffix
      prerelease_re='^(.+-|.*[0-9])(alpha|beta|a|b|rc)([0-9]*)(t?)$'
      matches=()
      match_bases=()
      match_stages=()
      match_pre_nums=()
      # For up to well over 1000 entries, loop is faster than `grep'
      # Bash < 4.4 treats empty arrays as unset with -u
      for candidate in "${DEFINITION_CANDIDATES[@]:-}"; do
          if [[ $candidate == "$prefix$suffix" ]]; then
              echo "$candidate"
              exit $exitcode;
          fi
          [[ $candidate == "$prefix"[-.]*"$suffix" ]] || continue
          # A few ms faster than incorporating them into the regex
          [[ $candidate == *-dev || $candidate == *-src || $candidate == *-latest ]] && continue
          if [[ $candidate =~ $prerelease_re ]]; then
              [[ -z $PRERELEASE ]] && continue
              [[ -z $suffix && -n ${BASH_REMATCH[4]:-} ]] && continue
              base="${BASH_REMATCH[1]%-}"
              case "${BASH_REMATCH[2]}" in
                  alpha|a) stage=1 ;;
                  beta|b)  stage=2 ;;
                  rc)      stage=3 ;;
              esac
              pre_num="${BASH_REMATCH[3]:-0}"
          else
              if [[ $candidate == *[0-9]t ]]; then
                  [[ -z $suffix ]] && continue
                  base="${candidate%t}"
              else
                  base="$candidate"
              fi
              stage=4
              pre_num=0
          fi
          matches+=("$candidate")
          match_bases+=("$base")
          match_stages+=("$stage")
          match_pre_nums+=("$pre_num")
      done

      if [[ ${#matches[@]} -gt 1 ]]; then
          # Compose a sorting key, followed by | and original value.
          # Normalize to 6 dot-separated base fields plus prerelease stage and number:
          # alpha/a=1, beta/b=2, rc=3, final=4.
          # Replace the first '-' separating flavor from version (e.g. pypy2.7-8.0.1 -> pypy2.7.8.0.1).
          matches=(\
              $({
                  IFS=.
                  for i in "${!matches[@]}"; do
                      parts=( ${match_bases[i]/-/.} )
                      printf '%s.%s.%s.%s.%s.%s.%s.%s.|%s\n' \
                          "${parts[0]:-0}" "${parts[1]:-0}" "${parts[2]:-0}" \
                          "${parts[3]:-0}" "${parts[4]:-0}" "${parts[5]:-0}" \
                          "${match_stages[i]}" "${match_pre_nums[i]}" "${matches[i]}"
                  done
                } \
                | sort -t. -k1,1r -k 2,2nr -k 3,3nr -k4,4nr -k5,5nr -k6,6nr -k7,7nr -k8,8nr \
                | cut -f2 -d $'|' \
              || true))
      fi
      DEFINITION="${matches[0]:-}"

      if [[ -n $DEFINITION ]]; then
          echo "$DEFINITION"
      else
          if [[ -z $BYPASS ]]; then
              echo "pyenv: no $([[ -z $FROM_KNOWN ]] && echo installed || echo known) versions match the prefix \`$prefix$suffix'" >&2
          else
              echo "$prefix$suffix"
          fi
          if [[ -z $FORCE ]]; then
              exitcode=1
          fi
      fi

  exit $exitcode
}
