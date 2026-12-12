## Agent skills

### Issue tracker

Issues live as GitHub issues in this repo (`sparklabx/lapt`), via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Default five-role vocabulary (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context layout — `CONTEXT.md` + `docs/adr/` at the repo root. See `docs/agents/domain.md`.

## Rules
- Run real `lapt` commands (`install`, `remove`, `init` against real apt) and any bwrap/proot experiments only through `test/sandbox.sh [cmd...]`, never on the host. The unit tests (`test/test_*.sh`) use fakes and run on the host.
- When finish implementin something, offer the user to run `ponytail-review` on the changes

