#!/usr/bin/env bash
# Vertical-slice tests for lib/wrap.sh, seam: lapt::wrap_top_level_bins only.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$ROOT/lib/wrap.sh"

fail=0
assert_eq() {
  local desc=$1 expected=$2 actual=$3
  if [[ $expected != "$actual" ]]; then
    printf 'FAIL: %s\n  expected: %q\n  actual:   %q\n' "$desc" "$expected" "$actual"
    fail=1
  fi
}

# the top-level package's own bin/ file stays put; its wrapper goes to
# .lapt/wrap/<name> and points at opt_dir (not work_dir)
test_own_bin_is_wrapped_aside() {
  local work_dir; work_dir=$(mktemp -d)
  mkdir -p "$work_dir/bin"
  printf 'real' > "$work_dir/bin/foo"

  printf 'bin/foo\t/x\tfoo\n' | lapt::wrap_top_level_bins "$work_dir" "/opt/foo" "foo" "/opt/foo/lib" "/opt/foo/bin"

  assert_eq "real binary untouched" "real" "$(cat "$work_dir/bin/foo" 2>/dev/null)"
  assert_eq "wrapper written under .lapt/wrap" \
    "$(printf '#!/bin/sh\nexport LD_LIBRARY_PATH="/opt/foo/lib:$LD_LIBRARY_PATH"\nexport PATH="/opt/foo/bin:$PATH"\nexec "/opt/foo/bin/foo" "$@"')" \
    "$(cat "$work_dir/.lapt/wrap/foo" 2>/dev/null)"

  rm -rf "$work_dir"
}

# verbatim layout (usr/bin) with a view prefix; foreign bins get no wrapper
test_verbatim_bin_wrapped_with_view_and_foreign_skipped() {
  local work_dir; work_dir=$(mktemp -d)

  printf 'usr/bin/foo\t/x\tfoo\nusr/bin/python3\t/y\tpython3\n' \
    | lapt::wrap_top_level_bins "$work_dir" "/opt/foo" "foo" "" "" "bwrap --x"

  assert_eq "wrapper execs the usr/bin path through the view" \
    "$(printf '#!/bin/sh\nexec bwrap --x "/opt/foo/usr/bin/foo" "$@"')" \
    "$(cat "$work_dir/.lapt/wrap/foo" 2>/dev/null)"
  if [[ -e $work_dir/.lapt/wrap/python3 ]]; then
    printf 'FAIL: foreign bin must not be wrapped\n'
    fail=1
  fi

  rm -rf "$work_dir"
}

test_own_bin_is_wrapped_aside
test_verbatim_bin_wrapped_with_view_and_foreign_skipped
if [[ $fail -eq 0 ]]; then echo "OK"; else exit 1; fi
