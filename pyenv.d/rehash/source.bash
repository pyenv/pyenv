PROTOTYPE_SOURCE_SHIM_PATH="${SHIM_PATH}/.pyenv-source-shim"

shims=()
source_shim_possible=
shopt -s nullglob
# Duplicate entries make no difference to the case statement. Reading
# each file directly also leaves stdin alone when there are no lists.
for source_list in "${BASH_SOURCE%/*}/source.d/"*.list; do
  while IFS= read -r source_line || [[ -n $source_line ]]; do
    source_line=${source_line%%#*}
    # A previous hook may have changed IFS, leaving blanks unsplit.
    [[ $source_line == *[![:space:]]* ]] || continue
    for shim in $source_line; do
      [ -n "${shim##*/}" ] || continue
      shims[${#shims[*]}]="${shim})return 0;;"
      # A pattern may match a shim even if its literal spelling is absent.
      if [[ $shim == *[![:alnum:]_.-]* || -e $SHIM_PATH/$shim || -L $SHIM_PATH/$shim ]]; then
        source_shim_possible=1
      fi
    done
  done < "$source_list"
done
shopt -u nullglob
eval "source_shim(){ case \"\${1##*/}\" in ${shims[@]} *)return 1;;esac;}"
# Even case-insensitive matching needs at least one pattern.
(( ${#shims[@]} )) || return 0
# Skip the directory walk if none of the listed names can match.
[[ -n $source_shim_possible ]] || shopt -q nocasematch || return 0

cat > "${PROTOTYPE_SOURCE_SHIM_PATH}" <<SH
[ -n "\$PYENV_DEBUG" ] && set -x
export PYENV_ROOT="${PYENV_ROOT}"
program="\$("$(command -v pyenv)" which "\${BASH_SOURCE##*/}")"
if [ -e "\${program}" ]; then
  . "\${program}" "\$@"
fi
SH
chmod +x "${PROTOTYPE_SOURCE_SHIM_PATH}"

shopt -s nullglob
for shim in "${SHIM_PATH}/"*; do
  if source_shim "${shim}"; then
    cp "${PROTOTYPE_SOURCE_SHIM_PATH}" "${shim}"
  fi
done
shopt -u nullglob

rm -f "${PROTOTYPE_SOURCE_SHIM_PATH}"
