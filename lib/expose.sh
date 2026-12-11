# Where a recorded rel path is exposed; empty for rels that aren't exposed.
lapt::expose_dest() {
  case $1 in
    bin/*|share/man/*) echo "$LAPT_HOME/$1" ;;
    share/bash-completion/completions/*)
      echo "${XDG_DATA_HOME:-$HOME/.local/share}/bash-completion/completions/${1##*/}" ;;
  esac
}

lapt::expose_add() {
  local pkg=$1
  local opt_dir="$LAPT_HOME/opt/$pkg"
  local rel src origin dest miss=0
  while IFS=$'\t' read -r rel src origin; do
    [[ $origin == "$pkg" ]] || continue
    dest=$(lapt::expose_dest "$rel")
    [[ -n $dest ]] || continue
    if [[ -L $dest && $(readlink "$dest") == "$opt_dir/$rel" ]]; then
      echo "$rel"
      continue
    fi
    mkdir -p "$(dirname "$dest")"
    if ln -s "$opt_dir/$rel" "$dest" 2>/dev/null; then
      echo "$rel"
    else
      echo "lapt: warning: could not expose $rel: $dest already exists" >&2
      miss=1
    fi
  done
  return "$miss"
}

lapt::expose_remove() {
  local pkg=$1
  local opt_dir="$LAPT_HOME/opt/$pkg"
  local rel dest
  while IFS= read -r rel; do
    dest=$(lapt::expose_dest "$rel")
    [[ -L $dest ]] || continue
    [[ $(readlink "$dest") == "$opt_dir/$rel" ]] || continue
    rm -f "$dest"
  done
}

# Warn for each exposed bin/X that another X earlier on PATH hides.
lapt::expose_shadowed() {
  local pkg=$1 rel found
  while IFS= read -r rel; do
    [[ $rel == bin/* ]] || continue
    found=$(type -P "${rel#bin/}")
    [[ -z $found || $found == "$LAPT_HOME/$rel" ]] \
      || echo "lapt: warning: ${rel#bin/} from $pkg is shadowed by $found" >&2
  done
}
