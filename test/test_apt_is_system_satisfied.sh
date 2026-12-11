#!/usr/bin/env bash
# Vertical-slice tests for lib/apt.sh, seam: lapt::is_system_satisfied only.
# dpkg -s and apt-cache policy are host state, so tests inject fake `dpkg`/
# `apt-cache` scripts ahead of the real ones on PATH; `--compare-versions`
# passes through to the real dpkg (pure, deterministic, no package-db read).
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$ROOT/lib/apt.sh"

fail=0
assert_eq() {
  local desc=$1 expected=$2 actual=$3
  if [[ $expected != "$actual" ]]; then
    printf 'FAIL: %s\n  expected: %q\n  actual:   %q\n' "$desc" "$expected" "$actual"
    fail=1
  fi
}

# fixture: dpkg_status["name"]="installed-version" (unset = not installed),
# candidate["name"]="candidate-version" (unset = unknown to apt-cache)
FAKEBIN=""
declare -gA DPKG_STATUS CANDIDATE
setup_fakes() {
  DPKG_STATUS=() CANDIDATE=()
  FAKEBIN=$(mktemp -d)
  cat > "$FAKEBIN/dpkg" <<'EOF'
#!/usr/bin/env bash
if [[ $1 == -s ]]; then
  v=$(cat "$FIXTURE_DIR/dpkg_status/$2" 2>/dev/null) || { echo "dpkg-query: package '$2' is not installed" >&2; exit 1; }
  echo "Package: $2"
  echo "Status: install ok installed"
  echo "Version: $v"
  exit 0
fi
exec /usr/bin/dpkg "$@"
EOF
  cat > "$FAKEBIN/apt-cache" <<'EOF'
#!/usr/bin/env bash
if [[ $1 == show ]]; then
  shift
  for n in "$@"; do cat "$FIXTURE_DIR/show/$n" 2>/dev/null; done
  exit 0
fi
if [[ $1 == policy ]]; then
  v=$(cat "$FIXTURE_DIR/candidate/$2" 2>/dev/null) || exit 0
  echo "$2:"
  echo "  Candidate: $v"
  exit 0
fi
exec /usr/bin/apt-cache "$@"
EOF
  chmod +x "$FAKEBIN/dpkg" "$FAKEBIN/apt-cache"
  export FIXTURE_DIR=$(mktemp -d)
  mkdir -p "$FIXTURE_DIR/dpkg_status" "$FIXTURE_DIR/candidate" "$FIXTURE_DIR/show"
  LAPT_CONSTRAINTS=()
}
fixture_installed() { printf '%s' "$2" > "$FIXTURE_DIR/dpkg_status/$1"; }
fixture_candidate() { printf '%s' "$2" > "$FIXTURE_DIR/candidate/$1"; }
# fixture_show <name> <stanza-text>: what `apt-cache show <name>` prints
fixture_show() { printf '%s\n' "$2" > "$FIXTURE_DIR/show/$1"; }
teardown_fakes() { rm -rf "$FAKEBIN" "$FIXTURE_DIR"; unset FIXTURE_DIR; }

# a single (non-group) name, installed at exactly the apt candidate version: satisfied
test_single_name_satisfied_prints_name_and_version() {
  setup_fakes
  fixture_installed libfoo 2.0
  fixture_candidate libfoo 2.0

  local out rc
  out=$(PATH="$FAKEBIN:$PATH" lapt::is_system_satisfied libfoo)
  rc=$?
  assert_eq "satisfied prints name+version" "libfoo 2.0" "$out"
  assert_eq "satisfied exits 0" "0" "$rc"

  teardown_fakes
}

# not installed at all: not satisfied, no output, nonzero exit
test_not_installed_is_unsatisfied() {
  setup_fakes
  fixture_candidate libfoo 2.0

  local out rc
  out=$(PATH="$FAKEBIN:$PATH" lapt::is_system_satisfied libfoo)
  rc=$?
  assert_eq "not installed: no output" "" "$out"
  if [[ $rc -eq 0 ]]; then
    printf 'FAIL: %s\n  expected nonzero exit, got 0\n' "not installed exits nonzero"
    fail=1
  fi

  teardown_fakes
}

# installed, but older than apt's current candidate: version comparison is
# out of scope (no per-edge constraint is available to compare against --
# see ADR-0007 correction; real apt itself treats an unversioned Depends as
# satisfied by mere presence). Any installed version satisfies.
test_installed_present_regardless_of_version_is_satisfied() {
  setup_fakes
  fixture_installed libfoo 1.0
  fixture_candidate libfoo 2.0

  local out rc
  out=$(PATH="$FAKEBIN:$PATH" lapt::is_system_satisfied libfoo)
  rc=$?
  assert_eq "satisfied regardless of version, prints installed version" "libfoo 1.0" "$out"
  assert_eq "satisfied exits 0" "0" "$rc"

  teardown_fakes
}

# OR-group: first alternative not installed, second is installed and
# satisfying -- group counts as satisfied via the second (ADR-0010 any-of rule)
test_or_group_satisfied_by_non_first_alternative() {
  setup_fakes
  fixture_candidate debconf 1.5
  fixture_installed cdebconf 1.5
  fixture_candidate cdebconf 1.5

  local out rc
  out=$(PATH="$FAKEBIN:$PATH" lapt::is_system_satisfied 'debconf|cdebconf')
  rc=$?
  assert_eq "non-first alternative satisfies the group" "cdebconf 1.5" "$out"
  assert_eq "group-satisfied exits 0" "0" "$rc"

  teardown_fakes
}

# run collect (closure groups on stdin) then check <group>; echoes "out|rc"
check() {
  local top=$1 group=$2 closure=$3 out rc
  PATH="$FAKEBIN:$PATH" lapt::collect_constraints "$top" <<<"$closure"
  out=$(PATH="$FAKEBIN:$PATH" lapt::is_system_satisfied "$group"); rc=$?
  echo "$out|$rc"
}

test_floor_met_and_unmet() {
  setup_fakes
  fixture_show app $'Package: app\nVersion: 1\nDepends: libfoo (>= 2.0)'
  fixture_installed libfoo 2.5
  assert_eq "floor met" "libfoo 2.5|0" "$(check app libfoo libfoo)"
  fixture_installed libfoo 1.9
  assert_eq "floor unmet" "|1" "$(check app libfoo libfoo)"
  teardown_fakes
}

test_multiple_constraints_all_must_hold() {
  setup_fakes
  fixture_show app $'Package: app\nDepends: libfoo (>= 2.0)'
  fixture_show libbar $'Package: libbar\nDepends: libfoo (<< 3.0)'
  fixture_installed libfoo 3.1
  assert_eq "second constraint fails" "|1" "$(check app libfoo $'libbar\nlibfoo')"
  fixture_installed libfoo 2.9
  assert_eq "both hold" "libfoo 2.9|0" "$(check app libfoo $'libbar\nlibfoo')"
  teardown_fakes
}

test_exact_and_upper_bounds() {
  setup_fakes
  fixture_show app $'Package: app\nDepends: libeq (= 1.0), libup (<= 2.0), liblt (<< 2.0)'
  fixture_installed libeq 1.0; fixture_installed libup 2.0; fixture_installed liblt 1.9
  assert_eq "= pass" "libeq 1.0|0" "$(check app libeq libeq)"
  assert_eq "<= pass" "libup 2.0|0" "$(check app libup libup)"
  assert_eq "<< pass" "liblt 1.9|0" "$(check app liblt liblt)"
  fixture_installed libeq 1.1; fixture_installed libup 2.1; fixture_installed liblt 2.0
  assert_eq "= fail" "|1" "$(check app libeq libeq)"
  assert_eq "<= fail" "|1" "$(check app libup libup)"
  assert_eq "<< fail" "|1" "$(check app liblt liblt)"
  teardown_fakes
}

test_parsing_arch_qualifiers_predepends_alternatives_no_depends() {
  setup_fakes
  fixture_show app $'Package: app\nPre-Depends: libpre:any (>= 3)\nDepends: libx:amd64 (>= 2) | liby (>= 1), libz'
  fixture_show bare $'Package: bare\nVersion: 1'
  fixture_installed libpre 2; fixture_installed libx 1; fixture_installed liby 1; fixture_installed libz 0.1
  assert_eq "pre-depends :any stripped, fails" "|1" "$(check app libpre $'bare\nlibpre')"
  assert_eq "unversioned dep unconstrained" "libz 0.1|0" "$(check app libz $'bare\nlibz')"
  # OR: first alternative fails its constraint, second passes
  assert_eq "or-group second passes" "liby 1|0" "$(check app 'libx|liby' 'libx|liby')"
  fixture_installed liby 0.5
  assert_eq "or-group both fail" "|1" "$(check app 'libx|liby' 'libx|liby')"
  teardown_fakes
}

test_first_stanza_wins() {
  setup_fakes
  fixture_show app $'Package: app\nDepends: libfoo (>= 2)\n\nPackage: app\nDepends: libfoo (>= 9)'
  fixture_installed libfoo 3
  assert_eq "first stanza only" "libfoo 3|0" "$(check app libfoo libfoo)"
  teardown_fakes
}

test_single_name_satisfied_prints_name_and_version
test_not_installed_is_unsatisfied
test_installed_present_regardless_of_version_is_satisfied
test_or_group_satisfied_by_non_first_alternative
test_floor_met_and_unmet
test_multiple_constraints_all_must_hold
test_exact_and_upper_bounds
test_parsing_arch_qualifiers_predepends_alternatives_no_depends
test_first_stanza_wins
if [[ $fail -eq 0 ]]; then echo "OK"; else exit 1; fi
