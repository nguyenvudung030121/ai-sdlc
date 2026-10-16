# Step 4 — VERIFY

```bash
bash ai-sdlc/bin/sdlc gate --prepush --quiet   # inner loop
bash ai-sdlc/bin/sdlc gate --full --quiet      # before gatekeeper / hand-off
```

| Gate | Checks |
|---|---|
| G0 ENV | dependencies installed, generated code fresh (packs: node, prisma, flutter, android, ios). **Red ⇒ nothing below is trustworthy.** Fix the environment, re-run. |
| G1 TRACE | changed test files carry the trace tag |
| G2 SECRET | no keys/tokens/.env in the diff (markdown included) |
| G3 LINT | no lint error added: each changed file vs its merge-base version (old errors WARN; a file new to the branch must be clean) |
| G4 TYPECHECK | error count ≤ baseline; above it, only errors not at the merge base fail (old ones WARN with their owner) |
| G5 TEST | failures ≤ baseline, passed ≥ floor (ratchet) |
| G6 BRANCH | no code changes on protected branches |
| G7 DATA-STATE | touching an UNKNOWN area ⇒ warn to audit |
| G8 MIGRATION | schema change ships a new migration; committed migrations untouched |
| G9 RULES/SPECS | golden files and spec `paths:` still exist (warn) |
| G10 E2E | applicable e2e (web/mobile) passed on the current code; with `--e2e` it runs them after every other gate is green |

- **Run it once, after the last edit.** The gate remembers a green run for the identical code, config and baseline (`cached`): the gatekeeper's call and any later call cost nothing,
  and touching a file without changing it is free. Changed code ⇒ measured again; a failed run is never remembered. `--no-cache` forces a fresh measurement (after changing dependencies).
- **e2e** (`sdlc e2e status|check|run`): runs automatically with `--e2e` and only when everything else is green (it writes to the e2e database).
  It can take minutes — use the Bash tool's maximum timeout (600000) or run it in the background and wait for it.
  States: `PASS` ok · `STALE` code changed after the last pass ⇒ re-run · `FAIL` read `/tmp/sdlc-e2e-<app>.log`, fix, re-run ·
  `NOTREADY` servers/emulator/simulator down ⇒ **stop with NEEDS_HUMAN** naming exactly what to start (agents never start servers, never skip or waive e2e) ·
  `NOSPEC` nothing covers the change (warn) · `WAIVED` only the user can set it.
- A gate/e2e/test log that is long (> ~100 lines): ask `ai-sdlc:scout` for a digest of the failing parts instead of reading it all yourself.
- Read every WARN and say why it is acceptable.
- Better than baseline ⇒ `--update-baseline` locks the improvement in (it can only tighten). Never edit baseline.env by hand.
- Exit 2 (blind gate) is red: nothing was measured — wrong base branch or empty diff.
- Before treating any error as a code bug, check whether G0 explains it.
