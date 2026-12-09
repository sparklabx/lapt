# Maintainer scripts: run only `postinst`, sandboxed, and keep only its alternatives

lapt has never run Debian maintainer scripts, so commands that a package creates in `postinst` never appear. traceroute's `.deb` ships only `traceroute.db`, `lft.db`, `traceproto.db`, `traceroute-nanog` and `tcptraceroute.db`; its `postinst` creates `traceroute`, `traceroute6`, `lft`, `traceproto` and `tcptraceroute` through `update-alternatives`. We decided to run `postinst` in a throwaway fake root, record its `update-alternatives` calls, and discard every other effect.

## Decided

- **`preinst`, `prerm`, `postrm`:** never run. Their jobs are creating system users, migrating conffiles, diversions (`dpkg-divert`), early debconf questions, and undoing what `postinst` did. None of these apply to a fresh tree under `~/.lapt`. `lapt remove` still only deletes `opt/<pkg>/` and unexposes. This is safe because of one invariant: nothing a maintainer script does persists outside `opt/<pkg>/`.
- **`postinst`:** run as `postinst configure` with an empty old-version argument, so it always takes the fresh-install path. lapt has no in-place upgrade; a newer version rebuilds `opt/<pkg>/` from scratch, so upgrade-fixup branches never apply.
- **Fake root:** the script runs in a throwaway view of the host, and the temp folder holding its writes is deleted afterwards.
  - **bwrap:** host `/` is read-only, with separate overlays on `/usr`, `/etc` and `/var`. bwrap rejects an overlay on `/` itself. Inside an unprivileged user namespace, host-root-owned directories stay unwritable even to namespace uid 0, so lapt pre-creates the host's readable directories in the overlay upper layer.
  - **proot:** host `/usr`, `/bin` and `/lib*` are mapped in. `/etc` is copied, skipping unreadable files. `/var`, `/tmp` and `$HOME` are empty temp folders, and the package's own files are mapped in.
- **Fake commands:** a stub folder goes first on `PATH`.
  - `update-alternatives` appends its arguments to a log and exits 0.
  - These become no-ops that exit 0: `adduser`, `addgroup`, `systemctl`, `deb-systemd-helper`, `deb-systemd-invoke`, `invoke-rc.d`, `update-rc.d`, `systemd-sysusers`, `systemd-tmpfiles`, `ldconfig`, `setcap`, `chown`, `dpkg-statoverride`, `dpkg-divert`, `dpkg-maintscript-helper`, `dpkg-trigger`.
  - Every other command is the real one, so loops built on `sed` and `grep` still work.
- **debconf:** `DEBIAN_FRONTEND=noninteractive` with the host's debconf (Priority: required), so every question takes its default answer. The answers are discarded with the temp folder; debconf is only there so the script doesn't abort before its alternatives.
- **What lapt keeps:** only the recorded alternatives whose link lives in `/usr/bin` or `/usr/sbin`, written as links in `opt/<pkg>/bin`. Names that exist only in `/etc/alternatives`, such as `x-www-browser`, are skipped. lapt prints a skip note built from which stubs were called, for example `traceroute: postinst skipped: service enable, user creation`.
- **Fallback (text scan):** lapt greps the literal `update-alternatives --install` lines from the script text. This misses loops. The rule depends on how the run went:
  - **The run succeeds:** only the recorded calls are used.
  - **The run fails (non-zero exit):** the recorded calls plus the text scan, de-duplicated, so literal lines after the failure point aren't lost.
  - **No bwrap and no proot:** only the text scan is used.
- **Command clashes:** there are no priorities. Alternative links go through the normal exposure path (`lib/expose.sh`): the first package installed keeps the command, and later ones get the existing "already exists" warning. Removing the winner does not hand the command over to the loser.
- **Triggers:** `DEBIAN/triggers` is ignored.
  - 742 of 750 trigger activations on a typical host are `ldconfig`, which is moot because wrappers and `lapt vendor` set library paths directly.
  - Host trigger processors never see `~/.lapt`. The one CLI-visible gap is the man search index, so lapt runs `mandb -uq` after install and remove when `mandb` exists.
  - GUI caches (GSettings schemas, gdk-pixbuf loaders, GIO modules) are deferred until GUI support; GTK apps installed through lapt may fail until then.

## Evidence

A prototype on Debian 13 (bwrap 0.12.0, proot 5.4.0):

- **traceroute:** both sandboxes recorded all 5 alternatives. A static parse found only `traceroute`, because the other four come from a loop over `${_ALTERNATIVE}`.
- **Survey of 20 CLI packages with a `postinst`:**
  - ca-certificates was the only one whose script creates a file the tool needs: its CA bundle `etc/ssl/certs/ca-certificates.crt`.
  - man-db aborted on a write to `/var/lib/man-db`. It has no alternatives, so nothing was lost.
  - The rest did only alternatives or system work.
  - The host filesystem was unchanged afterwards.
- **`mandb -uq`** (man-db 2.13.1) indexed a man directory derived from `PATH`, and `apropos` and `whatis` then found the page. It writes `index.db` and `cat*/` into that man directory itself, so exposure tracking and `lapt remove` must ignore those files.

## Considered Options

- **Static parsing only:** rejected as the primary path, because it misses loop-generated alternatives.
- **A per-package catalog of alternatives (`pkgenv`-style):** rejected; it only covers known packages.
- **Keeping all files the script creates:** deferred to a possible later change. The survey found only ca-certificates needing it, and the overlay capture depends on the remap layout (ADR-0018).
