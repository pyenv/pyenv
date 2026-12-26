# `pyenv-install` resolves each definition with `pyenv-latest` right after the
# hooks, so a `<prefix>:latest` argument only needs its suffix removed.
for i in ${!DEFINITIONS[*]}; do
  DEFINITIONS[$i]="${DEFINITIONS[$i]%:latest}"
done
