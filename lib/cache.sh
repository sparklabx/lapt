. "$(dirname "${BASH_SOURCE[0]}")/apt.sh"

lapt::cache_entry_path() {
  local name=$1 version=$2
  echo "$LAPT_HOME/cache/${name}_${version}"
}

lapt::cache_referenced() {
  local entry_dir=$1
  [[ -n $(find "$entry_dir" \( -type f -o -type l \) ! -links 1 -print -quit) ]]
}

lapt::cache_ensure() {
  local name=$1 version=$2
  local entry; entry=$(lapt::cache_entry_path "$name" "$version")
  [[ -d $entry/DEBIAN ]] && return 0

  local scratch; scratch=$(mktemp -d)
  echo "lapt: fetching ${name} ${version}..." >&2
  if ! lapt::fetch_deb "$name" "$version" "$scratch"; then
    rm -rf "$scratch"
    return 1
  fi
  local debfile; debfile=$(printf '%s\n' "$scratch"/*.deb)

  # Entries from before #20 lack control files (postinst). Add only those: the
  # data files may be hardlinked into opt/, so the entry can't be replaced.
  if [[ -d $entry ]]; then
    local rc=0
    dpkg -e "$debfile" "$scratch/DEBIAN" && mv "$scratch/DEBIAN" "$entry/DEBIAN" || rc=1
    rm -rf "$scratch"
    return $rc
  fi

  local parent tmp
  parent=$(dirname "$entry")
  mkdir -p "$parent"
  tmp=$(mktemp -d "$parent/.tmp.XXXXXX")
  lapt::extract_deb "$debfile" "$tmp"
  mv "$tmp" "$entry"
  rm -rf "$scratch"
}
