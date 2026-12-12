lapt::needs_wrapper() {
  local pkg=$1
  local rel src origin has_lib=0 has_bin=0
  while IFS=$'\t' read -r rel src origin; do
    case $rel in
      lib/*) has_lib=1 ;;
      bin/*) [[ $origin != "$pkg" ]] && has_bin=1 ;;
    esac
  done
  [[ $has_lib == 1 ]] && echo lib
  [[ $has_bin == 1 ]] && echo bin
}

# Debian policy (ch. 9) recommends private, binary-only support files a
# package needs but doesn't expose live under /usr/lib/<package-name>/ -- a
# compiled-in RUNPATH that assumes that system path is wrong once lapt
# relocates the package under $HOME/.lapt/opt.
# LD_LIBRARY_PATH outranks RUNPATH in the dynamic linker's search order, so
# listing that one policy-conventional subdir (if present) fixes it without
# touching the binary. A verbatim (remapped) usr/lib also keeps its
# <triplet>/ dirs, listed too. check_dir is where the dirs are checked to exist
# right now, final_dir is what the returned path is built from (where it'll
# actually run from).
lapt::lib_dir_list() {
  local check_dir=$1 final_dir=$2 pkg=$3 d
  local dirs=$final_dir
  [[ -d "$check_dir/$pkg" ]] && dirs+=":$final_dir/$pkg"
  for d in "$check_dir"/*-linux-gnu*/; do
    [[ -d $d ]] && d=${d%/} && dirs+=":$final_dir/${d##*/}"
  done
  echo "$dirs"
}

# Real binaries stay where they are; wrappers go to <opt>/.lapt/wrap/<name>.
# A wrapper exec'ing "foo.real" would make argv[0] differ from the name the
# binary was invoked as, which breaks multi-call binaries (unxz -> xz).
# $6 is an optional view prefix (see lapt::view_prefix).
lapt::wrap_top_level_bins() {
  local work_dir=$1 opt_dir=$2 pkg=$3 lib_dir=$4 bin_dir=$5 view=${6:-}
  local rel src origin
  mkdir -p "$work_dir/.lapt/wrap"
  while IFS=$'\t' read -r rel src origin; do
    [[ $origin == "$pkg" && ( $rel == bin/* || $rel == usr/bin/* ) ]] || continue
    # inside a view the binary is at /usr/bin/<name>, which is also the argv[0] it prints
    local target=$opt_dir/$rel
    [[ -n $view ]] && target=/$rel
    lapt::write_wrapper "$work_dir/.lapt/wrap/${rel##*/}" "$target" "$lib_dir" "$bin_dir" "$view"
  done
}

lapt::write_wrapper() {
  local script_path=$1 exec_target=$2 lib_dir=$3 bin_dir=$4 view=${5:-}
  {
    echo '#!/bin/sh'
    [[ -n $lib_dir ]] && printf 'export LD_LIBRARY_PATH="%s:$LD_LIBRARY_PATH"\n' "$lib_dir"
    [[ -n $bin_dir ]] && printf 'export PATH="%s:$PATH"\n' "$bin_dir"
    printf 'exec %s"%s" "$@"\n' "${view:+$view }" "$exec_target"
  } > "$script_path"
  chmod +x "$script_path"
}
