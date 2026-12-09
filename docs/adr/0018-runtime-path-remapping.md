# Runtime path remapping with bwrap, then proot, then wrappers

Many Debian binaries compile in absolute paths (`/usr/lib/git-core`, `/usr/share/bison`, `/usr/share/file`). lapt installs into `~/.lapt/opt/<pkg>/`, so those paths point nowhere. Today the only fix is a hand-written `pkgenv/<pkg>` entry (ADR-0015), which requires knowing every broken package in advance. We decided to make those paths resolve at runtime by running the package in a private filesystem view where its own files appear at `/usr`.

## Decided

The strategy is chosen per host and per package:

1. **bwrap works (unprivileged user namespaces available):** every package is remapped. The cost is a few milliseconds per command start.
2. **bwrap unavailable, proot works:** proot is used only for packages that detection flags, because proot's ptrace overhead is real.
3. **Neither works:** today's plain wrappers, and lapt prints a warning for each flagged package, for example `git: needs path remapping, but neither bwrap nor proot works on this host; it may not work`.

**`pkgenv/` and `lapt rewrap` are removed** when remapping lands (supersedes ADR-0015). They covered only three packages (git, file, bison), and only on hosts that have neither sandbox. The detection warning replaces them with no catalog to maintain. They stay until this change ships, so those three packages keep working in the meantime.

**lapt installs bubblewrap or proot itself** as ordinary lapt packages when it needs them, and prints a one-line notice. Both `.deb`s are a single binary. bwrap needs libc6, libcap2 and libselinux1; proot needs libc6 and libtalloc2.

**Remapped packages keep the verbatim Debian `usr/` layout** under `opt/<pkg>/`, so the path a binary compiled in exists inside the view. Packages that are not remapped stay flattened, as described in ADR-0014.

**Detection** decides whether a package needs remapping. lapt greps the package's files for absolute paths (`grep -aoE '/(usr|etc|var|lib)/...'`). A hit counts when the path, or its parent directory, is shipped by the package's dependency closure and is missing on the host. This supersedes ADR-0015's "no detection heuristic" clause.

Detection only answers yes or no per package; it does not list the exact paths to fix. A prototype confirmed this on a simulated minimal host:

- **Positives:** git, file and bison were flagged, each including the path `pkgenv/` fixes.
- **Negatives:** curl, jq, ripgrep, tree and htop were not flagged.
- **Speed:** scanning took about 1 s for git and under 0.15 s for the others.
- **Noise:** git's list included docs and example-script paths. This is acceptable because only the yes/no answer is used.

## Considered Options

- **Rebuild from source with a `~/.lapt` prefix:** deferred. It is correct but slow, and it needs a build toolchain on the host.
- **Grow the `pkgenv/` catalog, or keep it as a fallback:** rejected. It only covers cases someone has already hit, and the fallback case (no bwrap and no proot) is rare.

## Open

- Whether the remap view also maps the package's own `etc/`. file was flagged for `/etc/magic`, and git reads `/etc/gitconfig`.
- How bwrap places the package's `usr/` over the host's `/usr`: an overlay, or binds per path. The test of bwrap mounting onto a path that doesn't exist on the host has not been run.
- The false-positive rate of detection has only been measured on 5 negatives. A false positive costs speed (proot) but does not break anything.
