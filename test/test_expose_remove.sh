#!/usr/bin/env bash
# Vertical-slice tests for lib/expose.sh, seam: lapt::expose_remove only.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$ROOT/lib/expose.sh"

fail=0
assert_eq() {
  local desc=$1 expected=$2 actual=$3
  if [[ $expected != "$actual" ]]; then
    printf 'FAIL: %s\n  expected: %q\n  actual:   %q\n' "$desc" "$expected" "$actual"
    fail=1
  fi
}

# a symlink resolving into this package's own opt_dir is unlinked
test_own_symlink_removed() {
  local lapt_home opt; lapt_home=$(mktemp -d); opt="$lapt_home/opt/foo"
  mkdir -p "$opt/bin"; : > "$opt/bin/foo"
  mkdir -p "$lapt_home/bin"; ln -s "$opt/bin/foo" "$lapt_home/bin/foo"

  printf 'bin/foo\n' | LAPT_HOME="$lapt_home" lapt::expose_remove "foo"

  if [[ -e "$lapt_home/bin/foo" || -L "$lapt_home/bin/foo" ]]; then
    printf 'FAIL: %s\n  expected symlink removed, still present\n' "own symlink removed"
    fail=1
  fi

  rm -rf "$lapt_home"
}

# a verbatim package's symlink points at its wrapper (not at the rel path) and is unlinked too
test_wrapper_symlink_removed() {
  local lapt_home opt; lapt_home=$(mktemp -d); opt="$lapt_home/opt/foo"
  mkdir -p "$opt/.lapt/wrap" "$lapt_home/bin"; : > "$opt/.lapt/wrap/foo"
  ln -s "$opt/.lapt/wrap/foo" "$lapt_home/bin/foo"

  printf 'usr/bin/foo\n' | LAPT_HOME="$lapt_home" lapt::expose_remove "foo"

  if [[ -L "$lapt_home/bin/foo" ]]; then
    printf 'FAIL: expected wrapper symlink removed, still present\n'
    fail=1
  fi

  rm -rf "$lapt_home"
}

# a symlink that now resolves into a different package's opt_dir (claimed by a later install) is left alone
test_reclaimed_symlink_left_alone() {
  local lapt_home other; lapt_home=$(mktemp -d); other="$lapt_home/opt/other"
  mkdir -p "$other/bin"; : > "$other/bin/foo"
  mkdir -p "$lapt_home/bin"; ln -s "$other/bin/foo" "$lapt_home/bin/foo"

  printf 'bin/foo\n' | LAPT_HOME="$lapt_home" lapt::expose_remove "foo"

  assert_eq "reclaimed symlink still points at other pkg" \
    "$other/bin/foo" "$(readlink -f "$lapt_home/bin/foo")"

  rm -rf "$lapt_home"
}

# a package's own file is itself a symlink to a sibling file (e.g. Debian's
# make ships bin/gmake -> make) -- removal must compare against the literal,
# unresolved symlink target, not where it eventually resolves to, or the
# exposed alias is wrongly treated as foreign and left orphaned
test_own_symlink_alias_removed() {
  local lapt_home opt; lapt_home=$(mktemp -d); opt="$lapt_home/opt/foo"
  mkdir -p "$opt/bin"; : > "$opt/bin/foo"; ln -s foo "$opt/bin/gfoo"
  mkdir -p "$lapt_home/bin"; ln -s "$opt/bin/gfoo" "$lapt_home/bin/gfoo"

  printf 'bin/gfoo\n' | LAPT_HOME="$lapt_home" lapt::expose_remove "foo"

  if [[ -e "$lapt_home/bin/gfoo" || -L "$lapt_home/bin/gfoo" ]]; then
    printf 'FAIL: %s\n  expected symlink-alias removed, still present\n' "own symlink-alias removed"
    fail=1
  fi

  rm -rf "$lapt_home"
}

# a recorded completion row is removed from the XDG dir
test_completion_symlink_removed() {
  local lapt_home opt xdg; lapt_home=$(mktemp -d); opt="$lapt_home/opt/foo"; xdg=$(mktemp -d)
  local rel=share/bash-completion/completions/foo
  mkdir -p "$opt/${rel%/*}" "$xdg/bash-completion/completions"; : > "$opt/$rel"
  ln -s "$opt/$rel" "$xdg/bash-completion/completions/foo"

  printf '%s\n' "$rel" | LAPT_HOME="$lapt_home" XDG_DATA_HOME="$xdg" lapt::expose_remove "foo"

  if [[ -L "$xdg/bash-completion/completions/foo" ]]; then
    printf 'FAIL: expected completion symlink removed, still present\n'
    fail=1
  fi

  rm -rf "$lapt_home" "$xdg"
}

# a bin/X on PATH other than lapt's own is reported as shadowing
test_shadowed_bin_warns() {
  local lapt_home other err; lapt_home=$(mktemp -d); other=$(mktemp -d)
  printf '#!/bin/sh\n' > "$other/foo"; chmod +x "$other/foo"

  err=$(printf 'bin/foo\n' | PATH="$other:$PATH" LAPT_HOME="$lapt_home" lapt::expose_shadowed "foo" 2>&1)
  assert_eq "warning names pkg and shadowing path" \
    "lapt: warning: foo from foo is shadowed by $other/foo" "$err"

  rm -rf "$lapt_home" "$other"
}

test_own_symlink_removed
test_wrapper_symlink_removed
test_completion_symlink_removed
test_shadowed_bin_warns
test_reclaimed_symlink_left_alone
test_own_symlink_alias_removed
if [[ $fail -eq 0 ]]; then echo "OK"; else exit 1; fi
