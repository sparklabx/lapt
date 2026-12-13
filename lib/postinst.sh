# Maintainer scripts (ADR-0020): only postinst runs, sandboxed; only its
# update-alternatives calls are kept.

# Tokens of update-alternatives calls on stdin (one call per line) -> "link<TAB>target"
# for each --install/--slave whose link is in /usr/bin or /usr/sbin, de-duplicated.
lapt::alt_parse() {
  awk '
    function emit(l, t,  d) {
      d = l; sub(/\/[^\/]*$/, "", d)
      if ((d == "/usr/bin" || d == "/usr/sbin") && l !~ /[$`]/ && t ~ /^\// && t !~ /[$`]/ && !((l t) in s)) {
        s[l t] = 1; print l "\t" t
      }
    }
    { gsub(/["\047]/, ""); i = 1
      while (i <= NF && $i != "--install") i++
      if (i + 3 > NF) next
      emit($(i + 1), $(i + 3)); i += 5
      while ($i == "--slave" && i + 3 <= NF) { emit($(i + 1), $(i + 3)); i += 4 }
    }'
}

# Text scan of a script: the tokens after each literal "update-alternatives ... --install".
# shortcut: misses calls built in loops or variables, ADR-0020 accepts that.
lapt::alt_scan() {
  sed -e ':a' -e '/\\$/N; s/\\\n//; ta' "$1" |
    grep -E '^[^#]*update-alternatives.*--install' |
    sed -E 's/^.*update-alternatives[[:space:]]+//'
}

# Stub names (one per line, in call order) on stdin -> "service enable, user creation"
lapt::postinst_note() {
  awk '
    BEGIN { split("adduser addgroup systemd-sysusers", a); for (k in a) w[a[k]] = "user creation"
      split("systemctl deb-systemd-helper deb-systemd-invoke invoke-rc.d update-rc.d", a); for (k in a) w[a[k]] = "service enable"
      split("systemd-tmpfiles", a); for (k in a) w[a[k]] = "tmpfiles"
      split("ldconfig", a); for (k in a) w[a[k]] = "ldconfig"
      split("setcap", a); for (k in a) w[a[k]] = "capabilities"
      split("chown dpkg-statoverride", a); for (k in a) w[a[k]] = "ownership"
      split("dpkg-divert", a); for (k in a) w[a[k]] = "diversions"
      split("dpkg-maintscript-helper", a); for (k in a) w[a[k]] = "conffile migration"
      split("dpkg-trigger", a); for (k in a) w[a[k]] = "triggers" }
    ($0 in w) && !seen[w[$0]]++ { out = out (out == "" ? "" : ", ") w[$0] }
    END { if (out != "") print out }'
}

# lapt::postinst_run <bwrap|proot> <tool> <script> <cache_path> <dir>
# Runs the script as `postinst configure ""` in a throwaway view of the host.
# Writes <dir>/alts (update-alternatives calls) and <dir>/calls (other stubs called).
lapt::postinst_run() {
  local backend=$1 tool=$2 script=$3 cache=$4 d=$5 n r
  mkdir -p "$d/stubs" "$d/root/tmp"
  : > "$d/alts"; : > "$d/calls"
  printf '#!/bin/sh\nprintf "%%s " "$@" >> %q/alts; echo >> %q/alts\n' "$d" "$d" > "$d/stubs/update-alternatives"
  for n in adduser addgroup systemctl deb-systemd-helper deb-systemd-invoke invoke-rc.d update-rc.d \
           systemd-sysusers systemd-tmpfiles ldconfig setcap chown dpkg-statoverride dpkg-divert \
           dpkg-maintscript-helper dpkg-trigger; do
    printf '#!/bin/sh\necho %s >> %q/calls\n' "$n" "$d" > "$d/stubs/$n"
  done
  chmod +x "$d"/stubs/*
  cp "$script" "$d/postinst"; chmod +x "$d/postinst"

  local -a run=(env DEBIAN_FRONTEND=noninteractive HOME=/tmp "PATH=$d/stubs:$PATH" "$d/postinst" configure "")
  local -a cmd=(timeout 300)
  if [[ $backend == bwrap ]]; then
    # host / is read-only; writes land in overlay uppers under $d. The uppers need the
    # host's directories pre-created, or namespace-root can't write into root-owned ones.
    cmd+=("$tool" --ro-bind / / --dev-bind /dev /dev --tmpfs /tmp --bind "$d" "$d")
    for r in usr etc var; do
      local lower=/$r
      # a copy: overlayfs rejects a lower /etc with file mounts in it (Docker's hosts, resolv.conf)
      [[ $r == etc ]] && { mkdir -p "$d/etc.lower"; cp -a /etc/. "$d/etc.lower/" 2>/dev/null; lower=$d/etc.lower; }
      mkdir -p "$d/up/$r" "$d/wk/$r"
      (cd "$d/up/$r" && find "$lower" -mindepth 1 -type d -readable -printf '%P\0' 2>/dev/null | xargs -0 -r mkdir -p --)
      cmd+=(--overlay-src "$lower")
      [[ $r == usr && -d $cache/usr ]] && cmd+=(--overlay-src "$cache/usr")
      cmd+=(--overlay "$d/up/$r" "$d/wk/$r" "/$r")
    done
  else
    mkdir -p "$d/root/etc" "$d/root/var"
    cp -a /etc/. "$d/root/etc/" 2>/dev/null
    cmd+=(env PROOT_NO_SECCOMP=1 "$tool" -r "$d/root" -b /dev -b /proc -b "$d")
    for r in /usr /bin /sbin /lib /lib32 /lib64 /libx32; do [[ -e $r ]] && cmd+=(-b "$r"); done
    while IFS= read -r r; do cmd+=(-b "$cache/$r:/$r"); done < <(lapt::missing_in_host "$cache")
  fi
  "${cmd[@]}" "${run[@]}" </dev/null >"$d/out" 2>&1
}

# lapt::postinst_links <pkg> <cache_path> <backend> <tool>
# Prints "link<TAB>target" per alternative; the skip note goes to stderr.
# Success: recorded calls only. Failure: recorded + text scan. No backend: text scan.
lapt::postinst_links() {
  local pkg=$1 cache=$2 backend=$3 tool=$4 script=$2/DEBIAN/postinst d rc=0 note
  [[ -f $script ]] || return 0
  if [[ -z $backend ]]; then lapt::alt_scan "$script" | lapt::alt_parse; return 0; fi
  d=$(mktemp -d) || return 0
  lapt::postinst_run "$backend" "$tool" "$script" "$cache" "$d" || rc=$?
  { cat "$d/alts"; (( rc == 0 )) || lapt::alt_scan "$script"; } | lapt::alt_parse
  note=$(lapt::postinst_note < "$d/calls")
  [[ -z $note ]] || echo "lapt: $pkg: postinst skipped: $note" >&2
  # overlay workdirs are mode 000
  find "$d" -type d -exec chmod u+rwx {} \; 2>/dev/null; rm -rf "$d"
}

# lapt::alt_link <work_dir> <opt_dir> <pkg> <verbatim 0|1>
# stdin "link<TAB>target" -> symlinks in work_dir (plus wrapper copy), prints manifest rows.
lapt::alt_link() {
  local work_dir=$1 opt_dir=$2 pkg=$3 verbatim=$4 link target lrel trel
  while IFS=$'\t' read -r link target; do
    # sbin links go in bin/ too (ADR-0020), the only place exposure looks
    if (( verbatim )); then lrel=usr/bin/${link##*/}; trel=${target#/}; else lrel=bin/${link##*/}; trel=${target#/usr/}; fi
    [[ -e $work_dir/$trel && ! -e $work_dir/$lrel && ! -L $work_dir/$lrel ]] || continue
    mkdir -p "$work_dir/${lrel%/*}" "$work_dir/.lapt"
    ln -s "$(realpath -m --relative-to="$work_dir/${lrel%/*}" "$work_dir/$trel")" "$work_dir/$lrel"
    # the target's wrapper (library paths, remap view) serves the new name too, but
    # execs the link so argv[0] is the alternative's name (view, not vim.basic)
    local w=$work_dir/.lapt/wrap from to body
    if [[ ${trel#usr/} == bin/* && -f $w/${trel##*/} ]]; then
      if (( verbatim )); then
        from="\"/$trel\"" to="\"/$lrel\""
        # proot binds are per path and baked in; the new link needs its own
        grep -q PROOT_NO_SECCOMP "$w/${trel##*/}" && to="-b $(printf %q "$opt_dir/$lrel:/$lrel") $to"
      else
        from="\"$opt_dir/$trel\"" to="\"$opt_dir/$lrel\""
      fi
      body=$(<"$w/${trel##*/}")
      printf '%s\n' "${body/"$from"/"$to"}" > "$w/${lrel##*/}"
      chmod +x "$w/${lrel##*/}"
    fi
    echo "$lrel" >> "$work_dir/.lapt/alternatives"
    printf '%s\t%s\t%s\n' "$lrel" "$opt_dir/$lrel" "$pkg"
  done
}
