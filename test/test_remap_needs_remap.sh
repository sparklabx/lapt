#!/usr/bin/env bash
# Tests for lib/remap.sh, seam: lapt::needs_remap only (manifest rows on stdin).
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$ROOT/lib/cache.sh"
. "$ROOT/lib/remap.sh"

fail=0
assert_rc() {
  local desc=$1 expected=$2 actual=$3
  if [[ $expected != "$actual" ]]; then
    printf 'FAIL: %s\n  expected rc: %s\n  actual rc:   %s\n' "$desc" "$expected" "$actual"
    fail=1
  fi
}

# usage: run_case <ships-file-under-pkg> <embedded-path>
# Cache entry foo_1.0 ships usr/<shipped> and usr/bin/foo, which embeds <embedded>.
run_case() {
  local shipped=$1 embedded=$2 entry
  export LAPT_HOME; LAPT_HOME=$(mktemp -d)
  entry=$(lapt::cache_entry_path foo 1.0)
  mkdir -p "$entry/usr/bin" "$(dirname "$entry/$shipped")"
  printf 'x\0%s\0y' "$embedded" > "$entry/usr/bin/foo"
  : > "$entry/$shipped"
  lapt::needs_remap <<EOF
bin/foo	$entry/usr/bin/foo	foo
${shipped#usr/}	$entry/$shipped	foo
EOF
  local rc=$?
  rm -rf "$LAPT_HOME"
  return $rc
}

run_case usr/share/lapt-test-xyz/data /usr/share/lapt-test-xyz/data
assert_rc "shipped and missing on host is flagged" 0 $?

run_case usr/bin/env /usr/bin/env
assert_rc "shipped but present on host is not flagged" 1 $?

run_case usr/share/lapt-test-xyz/data /usr/share/lapt-test-other/data
assert_rc "path the closure does not ship is not flagged" 1 $?

run_case usr/share/lapt-test-xyz/bar /usr/share/lapt-test-xyz/foo
assert_rc "sibling in a shipped dir is flagged" 0 $?

run_case usr/bin/bar /usr/bin/lapt-test-absent
assert_rc "absent tool in a host dir (/usr/bin) is not flagged" 1 $?

exit $fail
