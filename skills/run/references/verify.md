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
| G3 LINT | changed files lint-clean |
| G4 TYPECHECK | error count ≤ baseline (ratchet) |
| G5 TEST | failures ≤ baseline, passed ≥ floor (ratchet) |
| G6 BRANCH | no code changes on protected branches |
| G7 DATA-STATE | touching an UNKNOWN area ⇒ warn to audit |
| G8 MIGRATION | schema change ships a new migration; committed migrations untouched |

- Read every WARN and say why it is acceptable.
- Better than baseline ⇒ `--update-baseline` locks the improvement in (it can only tighten). Never edit baseline.env by hand.
- Exit 2 (blind gate) is red: nothing was measured — wrong base branch or empty diff.
- Before treating any error as a code bug, check whether G0 explains it.
