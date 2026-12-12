# Reads install manifest rows (rel<TAB>src<TAB>origin) on stdin. Exit 0 if a
# bundled file embeds an absolute path that the closure ships (or whose parent
# dir it ships) and the host lacks -- i.e. the package needs path remapping.
lapt::needs_remap() {
  local rows hit; rows=$(cat)
  local -a files
  mapfile -t files < <(awk -F'\t' '$3 != "existing" { print $2 }' <<<"$rows")
  ((${#files[@]})) || return 1

  # Shipped set: original absolute path of each file plus all its ancestors
  # (src minus "$LAPT_HOME/cache/<entry>"). A hit outside the set counts via its
  # parent, and the parent is what must be missing, so /usr/bin/<absent tool>
  # doesn't count just because the closure ships something in /usr/bin.
  while IFS= read -r hit; do
    [[ -e $hit ]] || return 0
  done < <(
    printf '%s\0' "${files[@]}" |
    xargs -0 grep -aohsE '/(usr|etc|var|lib)/[A-Za-z0-9._+/-]+' -- | sort -u |
    awk -F'\t' -v c="$LAPT_HOME/cache/" '
      NR == FNR {
        if ($3 == "existing") next
        p = substr($2, length(c) + 1); sub(/^[^\/]*/, "", p)
        for (; p != ""; sub(/\/[^\/]*$/, "", p)) s[p] = 1
        next
      }
      $0 in s { print; next }
      { d = $0; sub(/\/[^\/]*$/, "", d); if (d in s) print d }
    ' <(printf '%s\n' "$rows") -
  )
  return 1
}

# Succeeds if bwrap at $1 can overlay /usr (needs bwrap >=0.10, kernel >=5.11,
# and permission to create user namespaces).
lapt::bwrap_ok() {
  local d rc; d=$(mktemp -d) || return 1
  "$1" --bind / / --overlay-src /usr --overlay-src "$d" --ro-overlay /usr true >/dev/null 2>&1
  rc=$?; rmdir "$d"; return $rc
}

# Prints shallowest rel paths under $1/$2 (default usr) that the host lacks.
lapt::missing_in_host() {
  local root=$1 rel=${2:-usr} e r
  for e in "$root/$rel"/*; do
    [[ -e $e ]] || continue # skips dangling symlinks: proot can't bind them
    r=$rel/${e##*/}
    if [[ -e /$r || -L /$r ]]; then
      [[ -d $e && ! -L $e ]] && lapt::missing_in_host "$root" "$r"
    else
      echo "$r"
    fi
  done
}

# Prints the command prefix a wrapper puts before the real binary: backend
# (bwrap|proot), its path, where the files live now, where they'll run from.
# bwrap: the package's usr/ is the top overlay layer (last --overlay-src).
# proot: no overlay, so bind each path the host lacks.
lapt::view_prefix() {
  local backend=$1 tool=$2 work_dir=$3 opt_dir=$4 r
  if [[ $backend == bwrap ]]; then
    # --bind / / alone leaves /dev unusable (EACCES on /dev/null)
    printf '%q --bind / / --dev-bind /dev /dev --overlay-src /usr --overlay-src %q --ro-overlay /usr' "$tool" "$opt_dir/usr"
  else
    # seccomp acceleration is a common source of proot failures (nix-portable disables it too)
    printf 'env PROOT_NO_SECCOMP=1 %q' "$tool"
    while IFS= read -r r; do
      printf ' -b %q' "$opt_dir/$r:/$r"
    done < <(lapt::missing_in_host "$work_dir")
  fi
}
