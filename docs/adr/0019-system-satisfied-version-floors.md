# A system-satisfied dependency must also meet every declared version constraint

Supersedes ADR-0007's name-only rule. ADR-0007 skips a closure member when `dpkg -s` says a package with that name is installed, and accepts as a known limitation that edges with a real version floor (e.g. `libgssapi-krb5-2 (>= 1.17)`) can be wrong. We decided to close that gap: a member counts as system-satisfied only if it is installed **and** its installed version meets every constraint that closure members declare on it.

## Decided

- **Source of constraints:** `apt-cache depends --recurse` emits bare names, so lapt reads the `Depends` and `Pre-Depends` fields from `apt-cache show` for each closure member. For each dependency name, it collects every constraint the closure places on it (`>=`, `<=`, `=`, `>>`, `<<`).
- **Check:** each constraint is checked with `dpkg --compare-versions <installed> <op> <version>` against the version `dpkg-query` reports as installed. A member is satisfied only when every constraint holds. Exact (`=`) and upper-bound (`<<`, `<=`) constraints are handled the same way as floors.
- **On failure:** lapt bundles its own copy, just as it does for a package that is not installed at all.
- **libc6 exception:** if libc6 fails the check, lapt stops with an error instead of bundling. A private libc next to the host's dynamic loader is not workable.
- OR-alternative groups keep the any-of rule (ADR-0010), with the version check applied to each alternative.

## Why not the candidate version

An earlier attempt compared the installed version against apt's *candidate* version, and it was too strict. It rejected libssl3 and libgnutls30, which apt itself leaves alone (see ADR-0007). The declared constraints are what apt honours. A read-only check of curl's 34 dependencies on Debian 13 shows the difference:

- **Candidate comparison:** bundles 2 dependencies (libbrotli1, zlib1g).
- **Constraint check:** bundles 0, which matches apt.

## Consequences

The `opt/<pkg>/.lapt/system-deps` record from ADR-0007 is unchanged. A skipped dependency can still go stale if the host later downgrades or removes it, and the repair is still remove-and-reinstall (ADR-0016).

Constraints are read from each closure member's candidate version, including members the host already has installed. On a host with pending upgrades (installed older than candidate), this can bundle a copy the host didn't need, for example libcurl when the curl candidate pins `libcurl4t64 (= <newer>)`. We accept this: it only costs disk, and it can't trigger the libc6 error within one release, because glibc's upstream version doesn't change during a release. The exact fix would be to read constraints only from members lapt bundles, which needs a re-check loop.
