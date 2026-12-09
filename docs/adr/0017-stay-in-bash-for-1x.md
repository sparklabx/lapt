# lapt stays in bash for 1.x; a compiled rewrite waits for a major version

We reopened the language question before starting the rework (remapping, version floors, maintainer scripts) and decided to keep lapt in bash for every 1.x release. A rewrite in a compiled language (Go is the likely choice) is allowed only together with a major version bump.

A static binary runs on any Linux, but lapt cannot use that reach: it shells out to `apt-cache`, `apt-get`, `dpkg-deb` and `dpkg --compare-versions`. Every host that has those also has bash, because bash is Essential on Debian and Ubuntu. The planned dnf and zypper targets (Fedora, openSUSE) ship bash in their base install as well. The new work also fits shell:

- Version comparison stays `dpkg --compare-versions`.
- The `postinst` runner (ADR-0020) executes shell scripts.
- bwrap/proot arguments are plain bash arrays.
- Aggregating `Depends` constraints (ADR-0019) is the only real parsing job, and it is small.

A compiled rewrite would bring real data structures, unit tests and an easier multi-backend design. It would also cost per-architecture builds (amd64, arm64), CI to produce them, and a rewrite of working code and tests.

## Considered Options

- **Go or Rust now:** rejected for 1.x for the reasons above. If a rewrite happens, Go is preferred over Rust, because lapt is mostly process orchestration and Go builds static binaries by default.
- **Python:** rejected, because it needs a runtime on minimal systems.

Revisit when the second package-manager backend (dnf or zypper) starts.
