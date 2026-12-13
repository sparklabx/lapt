#!/usr/bin/env bash
# Run a command (default: interactive shell) as a non-root user in a throwaway
# Debian container, with this repo mounted read-only at /lapt and bin/lapt on PATH.
# By default seccomp/apparmor are unconfined and bubblewrap is preinstalled, so
# bwrap works. SANDBOX_CONFINED=1 keeps Docker's default seccomp/apparmor and
# skips bubblewrap, so bwrap fails and lapt must fall back to proot.
set -eu
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ -t 0 ] && tty=-it || tty=-i
[ $# -eq 0 ] && set -- bash -l
if [ -n "${SANDBOX_CONFINED:-}" ]; then sec=""; pre=""; else
  sec="--security-opt seccomp=unconfined --security-opt apparmor=unconfined"; pre=bubblewrap
fi

# --tmpfs /tmp: bwrap overlay upper/work dirs (postinst fake root) can't live on Docker's overlayfs
exec docker run --rm $tty $sec --tmpfs /tmp:exec,mode=1777 \
  -v "$ROOT:/lapt:ro" -e DEBIAN_FRONTEND=noninteractive \
  debian:trixie \
  bash -c 'apt-get update -qq && apt-get install -qq -y '"$pre"' >/dev/null \
    && useradd -m u \
    && cd /home/u \
    && exec runuser -u u -- env HOME=/home/u USER=u PATH="/lapt/bin:$PATH" "$@"' _ "$@"
