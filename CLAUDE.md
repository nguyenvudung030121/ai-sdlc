# ai-sdlc-custom — rules for working on this repo

This repo is the plugin itself (core scripts + skills, agents, hooks). Projects receive a change only when its version moves.

## Release — every change, no exceptions
1. **Never commit or push to `main`.** Branch from an up-to-date `main`: `claude/<x.y.z>-<slug>`.
2. **Bump the version** in `.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json` (same value):
   patch for fixes, docs, CI and checks · minor for a change in how skills, agents, the gate or hooks behave.
   `CHANGELOG.md` starts with `## <x.y.z> — <yyyy-mm-dd>` describing the change; never leave an `## Unreleased` section.
3. **Run every check locally** before pushing: `tools/lint-shell.sh`, `test-gate.sh`, `test-hooks.sh`, `test-perf.sh`, `test-testdb.sh`, `test-night.sh`,
   `test-release.sh`, `python3 tools/test-report.py`, `bash tools/check-version.sh`, `python3 evals/run.py dry-run all`.
4. **Open a PR** with `gh pr create --base main` (summary + test plan).
5. **Wait for CI**: `core (ubuntu-latest)`, `core (macos-latest)` and `version` must all pass on the pull_request run (a push to a branch without a PR runs nothing).
   Red ⇒ fix on the same branch and push again. Never merge red, never skip a check.
6. **Merge** with `gh pr merge <n> --rebase --delete-branch` (linear history).
7. **Confirm the release**: the `version-branch` run on `main` created `version/<x.y.z>` and the release `v<x.y.z>`; `checks` on `main` is green.
8. **Tell the user** how projects get it: [docs/update.vi.md](docs/update.vi.md).

Never: force-push `main`, move a `version/*` branch, edit or delete a published release or tag.

## Docs
A new `sdlc` command or skill goes into `docs/commands.vi.md` (what, when, who runs it, what it writes) — `test-gate.sh` fails until it is there.

## Shell
Scripts must run on macOS bash 3.2 and BSD tools: no `${var,,}`, `mapfile`, `grep -P`, GNU-only `sed -i`/`date`/`stat` flags.
A variable directly followed by a non-ASCII character breaks bash 3.2 — write `${name}` (`tools/lint-shell.sh` checks it).
