shims=()
shopt -s nullglob
for shim in $(sort -u "${BASH_SOURCE%/*}/source.d/"*".list" | sed -e 's/#.*$//' -e '/^[[:space:]]*$/d'); do
  if [ -n "${shim##*/}" ]; then
    shims[${#shims[*]}]="${shim})return 0;;"
  fi
done
shopt -u nullglob
eval "source_shim(){ case \"\${1##*/}\" in ${shims[@]} *)return 1;;esac;}"

# The shims are already executable. Write the replacement in place instead of
# creating a temporary file and invoking cp for each sourceable shim.
printf -v source_shim_contents '[ -n "$PYENV_DEBUG" ] && set -x
export PYENV_ROOT="%s"
program="$("%s" which "${BASH_SOURCE##*/}")"
if [ -e "${program}" ]; then
  . "${program}" "$@"
fi
' "$PYENV_ROOT" "$(command -v pyenv)"

shopt -s nullglob
for shim in "${SHIM_PATH}/"*; do
  if source_shim "$shim" && [[ -f "$shim" ]]; then
    printf '%s' "$source_shim_contents" >| "$shim"
  fi
done
shopt -u nullglob

unset source_shim_contents
