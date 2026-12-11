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
