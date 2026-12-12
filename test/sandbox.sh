#!/usr/bin/env bash
# Run a command (default: interactive shell) as a non-root user in a throwaway
# Debian container, with this repo mounted read-only at /lapt and bin/lapt on PATH.
# seccomp/apparmor are unconfined so bwrap/proot can create user namespaces.
set -eu
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ -t 0 ] && tty=-it || tty=-i
[ $# -eq 0 ] && set -- bash -l

exec docker run --rm $tty \
  --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
  -v "$ROOT:/lapt:ro" -e DEBIAN_FRONTEND=noninteractive \
  debian:trixie \
  bash -c 'apt-get update -qq && apt-get install -qq -y bubblewrap >/dev/null \
    && useradd -m u \
    && cd /home/u \
    && exec runuser -u u -- env HOME=/home/u USER=u PATH="/lapt/bin:$PATH" "$@"' _ "$@"
