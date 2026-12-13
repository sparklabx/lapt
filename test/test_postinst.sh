#!/usr/bin/env bash
# Tests for lib/postinst.sh: alt_parse, alt_scan, postinst_note, postinst_links
# (no-backend and failing-backend fallbacks, via fake bwrap) and alt_link.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$ROOT/lib/remap.sh"
. "$ROOT/lib/wrap.sh"
. "$ROOT/lib/postinst.sh"

fail=0
assert_eq() {
  if [[ $2 != "$3" ]]; then
    printf 'FAIL: %s\n  expected: %q\n  actual:   %q\n' "$1" "$2" "$3"; fail=1
  fi
}
T=$(mktemp -d)

# install + slaves kept under /usr/bin and /usr/sbin; man pages, /etc names, variables dropped
assert_eq "alt_parse" \
"$(printf '/usr/bin/traceroute\t/usr/bin/traceroute.db\n/usr/bin/traceroute6\t/usr/bin/traceroute.db\n/usr/sbin/foo\t/usr/sbin/foo.db')" \
"$(lapt::alt_parse <<'EOF'
--install /usr/bin/traceroute traceroute /usr/bin/traceroute.db 50 --slave /usr/share/man/man8/traceroute.8.gz traceroute.8.gz /x --slave /usr/bin/traceroute6 traceroute6 /usr/bin/traceroute.db
--install /etc/alternatives/x-www-browser x-www-browser /usr/bin/b 10
--install /usr/bin/$name name /usr/bin/t 1
--install "/usr/sbin/foo" foo '/usr/sbin/foo.db' 1
--install /usr/bin/traceroute traceroute /usr/bin/traceroute.db 50
--remove traceroute /usr/bin/traceroute.db
EOF
)"

cat > "$T/postinst" <<'EOF'
#!/bin/sh
# update-alternatives --install /usr/bin/commented c /usr/bin/c 1
if [ "$1" = configure ]; then
  update-alternatives --install /usr/bin/a a /usr/bin/a.real 50 \
    --slave /usr/bin/a2 a2 /usr/bin/a.real
fi
for n in b; do update-alternatives --install /usr/bin/$n $n /usr/bin/$n.real 1; done
systemctl enable foo
adduser x
EOF
assert_eq "alt_scan" \
"$(printf '/usr/bin/a\t/usr/bin/a.real\n/usr/bin/a2\t/usr/bin/a.real')" \
"$(lapt::alt_scan "$T/postinst" | lapt::alt_parse)"

assert_eq "postinst_note in call order, de-duplicated" "service enable, user creation" \
  "$(printf 'systemctl\ndeb-systemd-helper\nadduser\n' | lapt::postinst_note)"
assert_eq "postinst_note empty" "" "$(printf '' | lapt::postinst_note)"

mkdir -p "$T/cache/DEBIAN"; cp "$T/postinst" "$T/cache/DEBIAN/postinst"
assert_eq "no backend: text scan only" "$(printf '/usr/bin/a\t/usr/bin/a.real\n/usr/bin/a2\t/usr/bin/a.real')" \
  "$(lapt::postinst_links p "$T/cache" "" "" 2>&1)"

# fake bwrap runs the trailing "env ..." command on the host (stubs only record)
cat > "$T/fakebwrap" <<'EOF'
#!/bin/bash
while [[ $# -gt 0 && $1 != env ]]; do shift; done
"$@"
exit "${FAKE_RC:-0}"
EOF
chmod +x "$T/fakebwrap"
cat > "$T/cache/DEBIAN/postinst" <<'EOF'
#!/bin/sh
update-alternatives --install /usr/bin/r r /usr/bin/r.real 1
for n in loop1 loop2; do update-alternatives --install /usr/bin/$n $n /usr/bin/r.real 1; done
systemctl enable foo
EOF
out=$(FAKE_RC=0 lapt::postinst_links p "$T/cache" bwrap "$T/fakebwrap" 2>&1)
assert_eq "success: recorded calls (incl. loop) + skip note" \
"$(printf '/usr/bin/r\t/usr/bin/r.real\n/usr/bin/loop1\t/usr/bin/r.real\n/usr/bin/loop2\t/usr/bin/r.real\nlapt: p: postinst skipped: service enable')" "$out"
cat >> "$T/cache/DEBIAN/postinst" <<'EOF'
update-alternatives --install /usr/bin/r r /usr/bin/r.real 1
EOF
out=$(FAKE_RC=1 lapt::postinst_links p "$T/cache" bwrap "$T/fakebwrap" 2>/dev/null)
assert_eq "failure: recorded + text scan, de-duplicated" \
"$(printf '/usr/bin/r\t/usr/bin/r.real\n/usr/bin/loop1\t/usr/bin/r.real\n/usr/bin/loop2\t/usr/bin/r.real')" "$out"

# alt_link: relative symlink, wrapper copy, rows; existing names and missing targets skipped
W=$T/work; mkdir -p "$W/bin" "$W/.lapt/wrap"
: > "$W/bin/t.db"; : > "$W/bin/own"
lapt::write_wrapper "$W/.lapt/wrap/t.db" /opt/p/bin/t.db /opt/p/lib ""
rows=$(printf '/usr/bin/t\t/usr/bin/t.db\n/usr/bin/own\t/usr/bin/t.db\n/usr/bin/gone\t/usr/bin/nope\n' \
  | lapt::alt_link "$W" /opt/p p 0)
assert_eq "alt_link rows" "$(printf 'bin/t\t/opt/p/bin/t\tp')" "$rows"
assert_eq "alt_link symlink" "t.db" "$(readlink "$W/bin/t")"
# the copy execs the link, so argv[0] is "t" (multi-call binaries dispatch on it)
assert_eq "alt_link wrapper copy execs the link" "$(sed 's|bin/t.db"|bin/t"|' "$W/.lapt/wrap/t.db")" "$(cat "$W/.lapt/wrap/t")"
assert_eq "alt_link records" "bin/t" "$(cat "$W/.lapt/alternatives")"

V=$T/verb; mkdir -p "$V/usr/bin" "$V/.lapt/wrap"; : > "$V/usr/bin/t.db"
mkdir -p "$V/usr/sbin"; : > "$V/usr/sbin/s.db"
lapt::write_wrapper "$V/.lapt/wrap/t.db" /usr/bin/t.db "" "" "env PROOT_NO_SECCOMP=1 /x/proot -b /opt/p/usr/bin/t.db:/usr/bin/t.db"
rows=$(printf '/usr/bin/t\t/usr/bin/t.db\n/usr/sbin/s\t/usr/sbin/s.db\n' | lapt::alt_link "$V" /opt/p p 1)
assert_eq "alt_link verbatim rows (sbin link lands in usr/bin)" \
  "$(printf 'usr/bin/t\t/opt/p/usr/bin/t\tp\nusr/bin/s\t/opt/p/usr/bin/s\tp')" "$rows"
assert_eq "alt_link sbin target path" "../sbin/s.db" "$(readlink "$V/usr/bin/s")"
assert_eq "alt_link proot wrapper copy binds and execs the link" \
  'exec env PROOT_NO_SECCOMP=1 /x/proot -b /opt/p/usr/bin/t.db:/usr/bin/t.db -b /opt/p/usr/bin/t:/usr/bin/t "/usr/bin/t" "$@"' \
  "$(tail -1 "$V/.lapt/wrap/t")"

rm -rf "$T"
if [[ $fail -eq 0 ]]; then echo "OK"; else exit 1; fi
